import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/config/app_environment.dart';
import 'package:fomowl_wallet/services/sentry_observability.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  group('AppEnvironment Sentry resolution', () {
    test(
      'resolveSentryEnvironment handles override, dev, staging, and prod',
      () {
        expect(
          resolveSentryEnvironment(
            configured: ' QA-Custom ',
            backendHost: 'core.owlletapp.com',
            isReleaseMode: true,
          ),
          'qa-custom',
        );
        expect(
          resolveSentryEnvironment(
            configured: '',
            backendHost: 'core.owlletapp.com',
            isReleaseMode: false,
          ),
          'development',
        );
        expect(
          resolveSentryEnvironment(
            configured: '',
            backendHost: 'corestaging.owlletapp.com',
            isReleaseMode: true,
          ),
          'staging',
        );
        expect(
          resolveSentryEnvironment(
            configured: '',
            backendHost: 'core.owlletapp.com',
            isReleaseMode: true,
          ),
          'production',
        );
      },
    );

    test('resolveSentryTracesSampleRate clamps and falls back safely', () {
      expect(resolveSentryTracesSampleRate(''), 0.1);
      expect(resolveSentryTracesSampleRate('bad'), 0.1);
      expect(resolveSentryTracesSampleRate('NaN'), 0.1);
      expect(resolveSentryTracesSampleRate('0.25'), 0.25);
      expect(resolveSentryTracesSampleRate('-0.5'), 0.0);
      expect(resolveSentryTracesSampleRate('4.2'), 1.0);
    });
  });

  group('SentryObservability scrubbing', () {
    test('scrubSentryText redacts bearer, owllet keys, wc URIs, and secrets', () {
      final sample = [
        'header Bearer jwt.token.sig and Authorization: secret_auth_header',
        'keys ow_whsec_abcdef ow_sk_live_secret123 ow_cs_sandbox_tok999 ow_ct_payload.hmac99 ow_v_grant.sig',
        'owllet://wc?uri=wc:topic123@2?symKey=supersecret',
        'query token=my_tok&privateKey=0x${'a' * 64}',
        'mnemonic: apple banana cherry dog',
      ].join('\n');

      final scrubbed = SentryObservability.scrubSentryText(sample);
      expect(scrubbed, isNot(contains('jwt.token.sig')));
      expect(scrubbed, isNot(contains('secret_auth_header')));
      expect(scrubbed, isNot(contains('ow_whsec_abcdef')));
      expect(scrubbed, isNot(contains('ow_sk_live_secret123')));
      expect(scrubbed, isNot(contains('ow_cs_sandbox_tok999')));
      expect(scrubbed, isNot(contains('payload.hmac99')));
      expect(scrubbed, isNot(contains('grant.sig')));
      expect(scrubbed, isNot(contains('supersecret')));
      expect(scrubbed, isNot(contains('apple banana')));
      expect(scrubbed, isNot(contains('my_tok')));
      expect(scrubbed, isNot(contains('a' * 64)));
      expect(scrubbed, contains('Bearer [REDACTED]'));
      expect(scrubbed, contains('Authorization: [REDACTED]'));
      expect(scrubbed, contains('wc:[REDACTED]'));
    });

    test(
      'scrubSentryEvent removes request headers/cookies and scrubs payloads',
      () {
        final breadcrumb = Breadcrumb(
          message: 'Pairing wc:abc@2?symKey=hide_me',
          data: <String, dynamic>{
            'passcode': '123456',
            'safe': 'Bearer abcdef.12345',
          },
        );
        final event = SentryEvent(
          message: SentryMessage(
            'Failed with Bearer secret.jwt.part and ow_pk_live_abc',
          ),
          exceptions: <SentryException>[
            SentryException(
              type: 'StateError',
              value: 'Token ow_v_live_hidden leaked with pin=9988',
            ),
          ],
          request: SentryRequest(
            url:
                'https://pay.owlletpay.com/checkout/ses_1?token=ow_cs_live_xyz',
            method: 'POST',
            queryString: 'token=ow_cs_live_xyz',
            cookies: 'owllet_cashin_auth=1',
            headers: <String, String>{'authorization': 'Bearer secret'},
            data: <String, dynamic>{'mnemonic': 'secret words'},
          ),
          breadcrumbs: <Breadcrumb>[breadcrumb],
          // ignore: deprecated_member_use
          extra: <String, dynamic>{
            'wrappingKey': 'deadbeef',
            'detail': 'ok for flow',
          },
        );

        final result =
            SentryObservability.scrubSentryEvent(event, Hint()) as SentryEvent;

        expect(result.message!.formatted, isNot(contains('secret.jwt.part')));
        expect(result.message!.formatted, isNot(contains('ow_pk_live_abc')));
        expect(
          result.exceptions!.first.value,
          isNot(contains('ow_v_live_hidden')),
        );
        expect(result.exceptions!.first.value, isNot(contains('9988')));
        expect(result.request!.headers, isEmpty);
        expect(result.request!.cookies, isNull);
        expect(result.request!.data, isNull);
        expect(result.request!.url, isNot(contains('ow_cs_live_xyz')));
        expect(result.breadcrumbs!.first.message, isNot(contains('hide_me')));
        expect(result.breadcrumbs!.first.data!['passcode'], '[REDACTED]');
        expect(
          result.breadcrumbs!.first.data!['safe'],
          contains('Bearer [REDACTED]'),
        );
        // ignore: deprecated_member_use
        expect(result.extra!['wrappingKey'], '[REDACTED]');
        // ignore: deprecated_member_use
        expect(result.extra!['detail'], 'ok for flow');
      },
    );
  });
}
