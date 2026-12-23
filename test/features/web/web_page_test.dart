@TestOn('vm')
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final index = File('web/index.html').readAsStringSync();
  final scripts = RegExp(r'<script([^>]*)>([\s\S]*?)</script>').allMatches(index).toList();

  final headers = {
    for (final rule in jsonDecode(File('firebase.json').readAsStringSync())['hosting']['headers'])
      for (final header in rule['headers']) header['key'] as String: header['value'] as String,
  };
  final policy = {
    for (final directive in headers['Content-Security-Policy']!.split('; ')) directive.split(' ').first: directive.split(' ').skip(1).toList(),
  };

  test('every script the page runs is a file it serves itself', () {
    for (final script in scripts) {
      final src = RegExp(r'src="([^"]+)"').firstMatch(script[1]!)?[1];
      if (src == null) {
        expect(script[1], contains('type="text/plain"'));
        continue;
      }
      final file = src.split('?').first;
      expect(File(file.startsWith('assets/') ? file.replaceFirst('assets/', '') : 'web/$file').existsSync(), isTrue, reason: src);
    }
  });

  test('the page holds the build values app_loader.js reads', () {
    final build = scripts.singleWhere((s) => s[1]!.contains('id="app-build"'))[2]!;
    // The text `flutter build` replaces, and the line a version bump changes.
    expect(build, contains('var serviceWorkerVersion = null'));
    expect(RegExp(r'scriptTag\.src = "main\.dart\.js\?version=\d+\.\d+\.\d+";').hasMatch(build), isTrue);
  });

  test('the policy allows the CanvasKit build this Flutter version loads', () {
    expect(policy['script-src'], containsAll(["'self'", "'wasm-unsafe-eval'", 'https://unpkg.com/canvaskit-wasm@0.37.1/bin/']));
    expect(policy['connect-src'], contains('https://unpkg.com/canvaskit-wasm@0.37.1/bin/'));
    expect(policy['script-src'], isNot(contains("'unsafe-inline'")));
  });

  test('the bundled jsQR is the published 1.4.0', () {
    expect(
      sha256.convert(File('assets/js/jsQR.js').readAsBytesSync()).toString(),
      'bc40c8a15196236b2314db0856f72ca0b49980cd5413b8c852a7349f5fee0859',
    );
  });
}
