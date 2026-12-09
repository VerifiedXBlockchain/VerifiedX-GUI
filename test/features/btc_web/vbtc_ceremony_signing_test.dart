import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/btc_web/services/vbtc_ceremony_signing.dart';

const _legacy = {
  'start_message': 'S1.START',
  'start_timestamp': 100,
  'share_distribution_message': 'S1.SHARE',
  'share_distribution_timestamp': 101,
};

Map<String, dynamic> _own({List<Map<String, dynamic>>? messages}) => {
      'session_id': 'S1',
      'messages': messages ??
          [
            {'key': 'start', 'message': 'S1.START', 'timestamp': 100},
            {'key': 'share_distribution', 'message': 'S1.SHARE', 'timestamp': 101},
            {'key': 'start_body', 'message': 'S1.BODY'},
          ],
    };

Map<String, dynamic> _rerun() => {
      'session_id': 'S2',
      'messages': [
        {'key': 'start', 'message': 'S2.START', 'timestamp': 102},
        {'key': 'share_distribution', 'message': 'S2.SHARE', 'timestamp': 103},
        {'key': 'start_body', 'message': 'S2.BODY'},
      ],
    };

Map<String, dynamic> _prepared({Object? sessions}) => {
      'success': true,
      'ceremony_id': 'CER_1',
      'session_id': 'S1',
      'messages_to_sign': _legacy,
      if (sessions != null) 'sessions': sessions,
    };

Future<String?> _fakeSign(String message) async => 'sig($message)';

void main() {
  group('signCeremonySessions', () {
    test('signs an extra text and a rerun session, and returns them in order by key', () async {
      final signed = await signCeremonySessions(
        ceremonySessionsToSign(_prepared(sessions: [_own(), _rerun()])),
        _fakeSign,
      );

      expect(signed, [
        {
          'session_id': 'S1',
          'signatures': [
            {'key': 'start', 'signature': 'sig(S1.START)', 'timestamp': 100},
            {'key': 'share_distribution', 'signature': 'sig(S1.SHARE)', 'timestamp': 101},
            {'key': 'start_body', 'signature': 'sig(S1.BODY)'},
          ],
        },
        {
          'session_id': 'S2',
          'signatures': [
            {'key': 'start', 'signature': 'sig(S2.START)', 'timestamp': 102},
            {'key': 'share_distribution', 'signature': 'sig(S2.SHARE)', 'timestamp': 103},
            {'key': 'start_body', 'signature': 'sig(S2.BODY)'},
          ],
        },
      ]);
      expect(ownSessionSignature(signed, 'start'), 'sig(S1.START)');
      expect(ownSessionSignature(signed, 'share_distribution'), 'sig(S1.SHARE)');
    });

    test('a Spyglass without sessions gives the two texts of messages_to_sign', () async {
      final signed = await signCeremonySessions(ceremonySessionsToSign(_prepared()), _fakeSign);

      expect(signed, [
        {
          'session_id': 'S1',
          'signatures': [
            {'key': 'start', 'signature': 'sig(S1.START)', 'timestamp': 100},
            {'key': 'share_distribution', 'signature': 'sig(S1.SHARE)', 'timestamp': 101},
          ],
        },
      ]);
    });

    test('a failed signature stops the ceremony', () async {
      expect(
        signCeremonySessions(
          ceremonySessionsToSign(_prepared(sessions: [_own()])),
          (message) async => message == 'S1.BODY' ? null : 'sig',
        ),
        throwsA(isA<CeremonySigningException>()),
      );
    });
  });

  group('ceremonySessionsToSign refuses', () {
    final start = {'key': 'start', 'message': 'S1.START', 'timestamp': 100};
    final share = {'key': 'share_distribution', 'message': 'S1.SHARE', 'timestamp': 101};
    final cases = <String, Object>{
      'an empty list': <Object>[],
      'a first session that is not the ceremony session': [_rerun()],
      'a repeated session': [_own(), _own()],
      'a session without texts': [_own(messages: [])],
      'a session without its share distribution text': [
        _own(messages: [start])
      ],
      'a repeated key': [
        _own(messages: [start, share, start])
      ],
      'an empty text': [
        _own(messages: [
          start,
          share,
          {'key': 'start_body', 'message': ''}
        ])
      ],
      'a start text other than messages_to_sign': [
        _own(messages: [
          {'key': 'start', 'message': 'OTHER', 'timestamp': 100},
          share
        ])
      ],
      'a time that is not an integer': [
        _own(messages: [
          start,
          share,
          {'key': 'start_body', 'message': 'B', 'timestamp': '1'}
        ])
      ],
    };
    cases.forEach((name, sessions) {
      test(name, () {
        expect(() => ceremonySessionsToSign(_prepared(sessions: sessions)), throwsA(isA<CeremonySigningException>()));
      });
    });
  });
}
