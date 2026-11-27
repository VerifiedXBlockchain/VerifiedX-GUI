import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/singletons.dart';
import '../../core/storage.dart';
import 'account_update_copy.dart';
import 'models/account_update_run.dart';
import 'services/account_update_backend.dart';

/// Keeps account update runs between reloads, keyed by the old address.
/// Runs hold addresses and transaction hashes only, never keys.
abstract class AccountUpdateStore {
  AccountUpdateRun? read(String oldAddress);
  Future<void> write(AccountUpdateRun run);
  void clear(String oldAddress);
}

class StorageAccountUpdateStore implements AccountUpdateStore {
  static const key = 'ACCOUNT_UPDATE_RUNS';

  Map<String, dynamic> _all() => singleton<Storage>().getMap(key) ?? {};

  @override
  AccountUpdateRun? read(String oldAddress) {
    final raw = _all()[oldAddress];
    if (raw is! String) return null;
    try {
      return AccountUpdateRun.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      print('Stored account update for $oldAddress could not be read: $e');
      return null;
    }
  }

  @override
  Future<void> write(AccountUpdateRun run) {
    final all = _all();
    all[run.oldAddress] = jsonEncode(run.toJson());
    return singleton<Storage>().setMap(key, all);
  }

  @override
  void clear(String oldAddress) {
    final all = _all()..remove(oldAddress);
    singleton<Storage>().setMap(key, all).catchError((Object e) {
      print('Could not clear the stored account update: $e');
    });
  }
}

/// Runs the steps of an account update one at a time: each is built, its
/// hash saved, broadcast, and confirmed before the next starts. The run is
/// saved after every change, so a reload resumes it. A step that may already
/// be on the network is looked up, never rebuilt, until it is found or the
/// network has had [notFoundGrace] to show it.
class AccountUpdateEngine {
  final AccountUpdateBackend backend;
  final AccountUpdateStore store;
  final void Function(AccountUpdateRun run) onChange;
  final Duration pollInterval;
  final Duration notFoundGrace;

  /// After this long a step still waiting is flagged as slow for the UI.
  final Duration slowAfter;

  AccountUpdateRun _run;
  bool _running = false;
  bool _disposed = false;
  String? _slowStepId;

  AccountUpdateEngine({
    required this.backend,
    required this.store,
    required AccountUpdateRun run,
    required this.onChange,
    this.pollInterval = const Duration(seconds: 8),
    this.notFoundGrace = const Duration(minutes: 10),
    this.slowAfter = const Duration(minutes: 3),
  }) : _run = run;

  AccountUpdateRun get run => _run;
  bool get isRunning => _running;

  /// The step that has waited longer than [slowAfter], if any.
  String? get slowStepId => _slowStepId;

  void dispose() => _disposed = true;

  Future<void> _save(AccountUpdateRun run) async {
    _run = run;
    onChange(run);
    try {
      await store.write(run);
    } catch (e) {
      // The run goes on: the hash is already in memory and the step is
      // looked up before anything is rebuilt. Only a reload loses it.
      print('Could not save the account update: $e');
    }
  }

  Future<void> _update(AccountUpdateStep step) => _save(_run.replaceStep(step));

  /// Works through the steps until all are done or one stops. Returns at
  /// once if it is already running.
  Future<void> runAll() async {
    if (_running) return;
    _running = true;
    try {
      while (!_disposed) {
        final step = _run.current;
        if (step == null || step.status == AccountUpdateStepStatus.failed) break;
        final ok = await _runStep(step);
        if (!ok) break;
      }
    } finally {
      _running = false;
      _slowStepId = null;
      if (!_disposed) onChange(_run);
    }
  }

  /// Retries a stopped step. If it had a transaction, that is looked up
  /// first and adopted when the network has it.
  Future<void> retry(String stepId) async {
    final step = _run.steps.firstWhere((s) => s.id == stepId);
    if (step.status != AccountUpdateStepStatus.failed) return;
    if (step.txHash != null || step.kind == AccountUpdateStepKind.btc) {
      final probe = await _probe(step);
      if (probe == AccountUpdateProbe.confirmed) {
        await _update(step.copyWith(status: AccountUpdateStepStatus.confirmed, clearError: true));
        return runAll();
      }
      if (probe == AccountUpdateProbe.pending) {
        await _update(step.copyWith(status: AccountUpdateStepStatus.sent, clearError: true));
        return runAll();
      }
    }
    await _update(step.copyWith(status: AccountUpdateStepStatus.pending, clearTxHash: true, clearError: true));
    return runAll();
  }

  /// Leaves a stopped step out. VFX is never skipped: it is the step that
  /// empties the account.
  Future<void> skip(String stepId) async {
    final step = _run.steps.firstWhere((s) => s.id == stepId);
    if (step.kind == AccountUpdateStepKind.vfx || step.isDone || step.mayBeInFlight) return;
    await _update(step.copyWith(status: AccountUpdateStepStatus.skipped, clearError: true));
    return runAll();
  }

  Future<AccountUpdateProbe> _probe(AccountUpdateStep step) async {
    try {
      return await backend.probe(step, _run);
    } catch (e) {
      print('Account update lookup failed: $e');
      return AccountUpdateProbe.pending;
    }
  }

  Future<bool> _fail(AccountUpdateStep step, Object error) async {
    final message = error is AccountUpdateException ? error.message : AccountUpdateCopy.errorBroadcast;
    if (error is! AccountUpdateException) print('Account update step ${step.id} failed: $error');
    await _update(step.copyWith(status: AccountUpdateStepStatus.failed, error: message));
    return false;
  }

  Future<bool> _runStep(AccountUpdateStep step) async {
    if (step.mayBeInFlight) return _awaitConfirmation(step);

    final PreparedAccountUpdateStep prepared;
    try {
      prepared = await backend.prepare(step, _run);
    } on AccountUpdateNothingToMove {
      await _update(step.copyWith(status: AccountUpdateStepStatus.skipped, clearError: true));
      return true;
    } catch (e) {
      return _fail(step, e);
    }

    var current = step.copyWith(status: AccountUpdateStepStatus.broadcasting, txHash: prepared.txHash, clearError: true);
    await _update(current);

    try {
      final hashFromBroadcast = await prepared.broadcast();
      current = current.copyWith(status: AccountUpdateStepStatus.sent, txHash: hashFromBroadcast);
      await _update(current);
    } catch (e) {
      // The hash stays: if the broadcast went out after all, a retry finds
      // it instead of sending again.
      return _fail(current, e);
    }

    return _awaitConfirmation(current);
  }

  Future<bool> _awaitConfirmation(AccountUpdateStep step) async {
    final started = DateTime.now();
    DateTime? missingSince;
    while (!_disposed) {
      final probe = await _probe(step);
      if (probe == AccountUpdateProbe.confirmed) {
        _slowStepId = null;
        await _update(step.copyWith(status: AccountUpdateStepStatus.confirmed, clearError: true));
        return true;
      }
      if (probe == AccountUpdateProbe.notFound) {
        missingSince ??= DateTime.now();
        if (DateTime.now().difference(missingSince) >= notFoundGrace) {
          return _fail(step, const AccountUpdateException(AccountUpdateCopy.errorNotFound));
        }
      } else {
        missingSince = null;
      }
      if (_slowStepId != step.id && DateTime.now().difference(started) >= slowAfter) {
        _slowStepId = step.id;
        onChange(_run);
      }
      await Future.delayed(pollInterval);
    }
    return false;
  }

  @visibleForTesting
  set runForTesting(AccountUpdateRun run) => _run = run;
}
