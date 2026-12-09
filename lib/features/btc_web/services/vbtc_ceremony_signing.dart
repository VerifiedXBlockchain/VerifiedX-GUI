/// The texts the owner signs to start a vBTC vault's key ceremony, and their
/// signatures going back to `/btc/vbtc-v2/ceremony/execute/`.
///
/// Spyglass serves `sessions` with the ceremony prepare: the ceremony's own
/// session first, then each rerun session, each listing every text the node
/// asks the owner to sign under a key. The wallet signs every text of every
/// session in the order given and returns the signatures by key, so a text
/// the node adds needs no wallet change. A Spyglass without `sessions` serves
/// only `messages_to_sign`, the ceremony's own start and share distribution
/// texts, which are signed as before.

const int _maxCeremonySessions = 8;
const int _maxCeremonyTexts = 8;

class CeremonyText {
  final String key;
  final String message;
  final int? timestamp;

  const CeremonyText({required this.key, required this.message, this.timestamp});
}

class CeremonySession {
  final String sessionId;
  final List<CeremonyText> texts;

  const CeremonySession({required this.sessionId, required this.texts});

  CeremonyText text(String key) => texts.firstWhere(
        (t) => t.key == key,
        orElse: () => throw CeremonySigningException('Ceremony session $sessionId lacks its $key text'),
      );
}

class CeremonySigningException implements Exception {
  final String message;
  CeremonySigningException(this.message);

  @override
  String toString() => message;
}

/// Every session to sign, read from a prepare response. Throws a
/// [CeremonySigningException] when the response is malformed, or when its first
/// session is not the response's own session with the texts of
/// `messages_to_sign` (those still go back in the fields older nodes read).
List<CeremonySession> ceremonySessionsToSign(Map<String, dynamic> prepared) {
  final sessionId = prepared['session_id'];
  final legacy = prepared['messages_to_sign'];
  if (sessionId is! String || legacy is! Map) {
    throw CeremonySigningException('Ceremony prepare returned no session to sign');
  }
  final legacyStart = CeremonyText(
    key: 'start',
    message: legacy['start_message'] as String,
    timestamp: legacy['start_timestamp'] as int,
  );
  final legacyShare = CeremonyText(
    key: 'share_distribution',
    message: legacy['share_distribution_message'] as String,
    timestamp: legacy['share_distribution_timestamp'] as int,
  );

  final raw = prepared['sessions'];
  if (raw == null) {
    return [
      CeremonySession(sessionId: sessionId, texts: [legacyStart, legacyShare])
    ];
  }
  if (raw is! List || raw.isEmpty || raw.length > _maxCeremonySessions) {
    throw CeremonySigningException('Ceremony prepare returned ${raw is List ? raw.length : 'no'} sessions');
  }

  final sessions = <CeremonySession>[];
  final seenSessions = <String>{};
  for (final entry in raw) {
    final id = entry is Map ? entry['session_id'] : null;
    if (id is! String || id.isEmpty || !seenSessions.add(id)) {
      throw CeremonySigningException('Ceremony prepare returned a session without a distinct session_id');
    }
    final messages = (entry as Map)['messages'];
    if (messages is! List || messages.isEmpty || messages.length > _maxCeremonyTexts) {
      throw CeremonySigningException('Ceremony session $id has no texts to sign');
    }
    final texts = <CeremonyText>[];
    final keys = <String>{};
    for (final m in messages) {
      final key = m is Map ? m['key'] : null;
      if (key is! String || key.isEmpty || !keys.add(key)) {
        throw CeremonySigningException('Ceremony session $id has a text without a distinct key');
      }
      final message = (m as Map)['message'];
      if (message is! String || message.isEmpty) {
        throw CeremonySigningException('Ceremony session $id has an empty $key text');
      }
      final timestamp = m['timestamp'];
      if (timestamp != null && timestamp is! int) {
        throw CeremonySigningException('Ceremony session $id has a $key time that is not an integer');
      }
      texts.add(CeremonyText(key: key, message: message, timestamp: timestamp as int?));
    }
    if (!keys.contains('start') || !keys.contains('share_distribution')) {
      throw CeremonySigningException('Ceremony session $id lacks its start or share distribution text');
    }
    sessions.add(CeremonySession(sessionId: id, texts: texts));
  }

  final own = sessions.first;
  if (own.sessionId != sessionId ||
      own.text('start').message != legacyStart.message ||
      own.text('start').timestamp != legacyStart.timestamp ||
      own.text('share_distribution').message != legacyShare.message ||
      own.text('share_distribution').timestamp != legacyShare.timestamp) {
    throw CeremonySigningException('Ceremony prepare sessions do not match its messages_to_sign');
  }
  return sessions;
}

/// Signs every text of every session in order with [sign] and returns the
/// `sessions` body for the execute call. Throws a [CeremonySigningException]
/// if any signature fails.
Future<List<Map<String, dynamic>>> signCeremonySessions(
  List<CeremonySession> sessions,
  Future<String?> Function(String message) sign,
) async {
  final signed = <Map<String, dynamic>>[];
  for (final session in sessions) {
    final signatures = <Map<String, dynamic>>[];
    for (final text in session.texts) {
      final signature = await sign(text.message);
      if (signature == null || signature.isEmpty) {
        throw CeremonySigningException('Could not sign the ${text.key} text of ceremony session ${session.sessionId}');
      }
      signatures.add({
        'key': text.key,
        'signature': signature,
        if (text.timestamp != null) 'timestamp': text.timestamp,
      });
    }
    signed.add({'session_id': session.sessionId, 'signatures': signatures});
  }
  return signed;
}

/// The signature under [key] in the ceremony's own (first) signed session.
String ownSessionSignature(List<Map<String, dynamic>> signed, String key) {
  final signatures = signed.first['signatures'] as List<Map<String, dynamic>>;
  return signatures.firstWhere((s) => s['key'] == key)['signature'] as String;
}
