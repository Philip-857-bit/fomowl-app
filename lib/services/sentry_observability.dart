import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../config/app_environment.dart';

/// Wallet-safe Sentry initialization, error capture, and PII/secret scrubbing.
class SentryObservability {
  SentryObservability._();

  static bool _initialized = false;

  static final RegExp _bearerRe = RegExp(
    r'\bBearer\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _owlletKeyRe = RegExp(
    r'\bow_(?:sk|pk|cs|ct|v|whsec)_(?:(?:live|test|sandbox)_)?[A-Za-z0-9_.-]+',
  );
  static final RegExp _wcUriRe = RegExp(
    r'wc:[^\s"'
    '<>]+',
  );
  static final RegExp _kvSecretRe = RegExp(
    r'(\b(?:symKey|token|key|secret|password|passcode|pin|mnemonic|seed|phrase|private_key|privateKey|wrappingKey|encryptedVault|authorization|cookie)\s*[=:]\s*)([^\s&"'
    ',}]+)',
    caseSensitive: false,
  );
  static final RegExp _labeledMnemonicRe = RegExp(
    r'(\b(?:mnemonic|seed\s*phrase|secret\s*phrase|recovery\s*phrase)\b\s*[:=]\s*)([^\r\n]+)',
    caseSensitive: false,
  );
  static final RegExp _labeledHexKeyRe = RegExp(
    r'(\b(?:private\s*key|privkey|secret\s*key|seed|wrapping\s*key)\b[^0-9a-fA-Fx]{0,8})(0x)?([0-9a-fA-F]{64,128})\b',
    caseSensitive: false,
  );

  static const List<String> _sensitiveKeySubstrings = <String>[
    'mnemonic',
    'seed',
    'phrase',
    'private',
    'passcode',
    'pin',
    'password',
    'secret',
    'token',
    'auth',
    'cookie',
    'symkey',
    'vault',
    'wrappingkey',
    'signature',
    'email',
    'otp',
    'account_number',
    'accountnumber',
  ];

  static bool get isEnabled =>
      _initialized && AppEnvironment.sentryDsn.isNotEmpty;

  static Future<void> runGuarded(Future<void> Function() appRunner) async {
    final dsn = AppEnvironment.sentryDsn;
    if (dsn.isEmpty) {
      _initialized = false;
      await appRunner();
      return;
    }

    await SentryFlutter.init(
      (options) {
        options.dsn = dsn;
        options.environment = AppEnvironment.sentryEnvironment;
        options.tracesSampleRate = AppEnvironment.sentryTracesSampleRate;
        options.sendDefaultPii = false;
        options.attachScreenshot = false;
        options.attachViewHierarchy = false;
        options.reportSilentFlutterErrors = false;
        options.beforeSend = scrubSentryEvent;
        options.beforeBreadcrumb = scrubSentryBreadcrumb;
      },
      appRunner: () async {
        _initialized = true;
        await appRunner();
      },
    );
  }

  static Future<void> captureException(
    Object error, {
    StackTrace? stackTrace,
    String? hint,
  }) async {
    if (!isEnabled) return;
    await Sentry.captureException(
      error,
      stackTrace: stackTrace,
      hint: hint == null
          ? null
          : Hint.withMap({'context': scrubSentryText(hint)}),
    );
  }

  @visibleForTesting
  static void setInitializedForTesting(bool value) {
    _initialized = value;
  }

  static bool isSensitiveKey(String key) {
    final lower = key.toLowerCase();
    for (final marker in _sensitiveKeySubstrings) {
      if (lower.contains(marker)) {
        return true;
      }
    }
    return false;
  }

  static String scrubSentryText(String input) {
    if (input.isEmpty) return input;
    var scrubbed = input;
    scrubbed = scrubbed.replaceAll(_bearerRe, 'Bearer [REDACTED]');
    scrubbed = scrubbed.replaceAll(_owlletKeyRe, '[REDACTED]');
    scrubbed = scrubbed.replaceAll(_wcUriRe, 'wc:[REDACTED]');
    scrubbed = scrubbed.replaceAllMapped(
      _labeledMnemonicRe,
      (m) => '${m.group(1)}[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _kvSecretRe,
      (m) => '${m.group(1)}[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _labeledHexKeyRe,
      (m) => '${m.group(1)}[REDACTED]',
    );
    return scrubbed;
  }

  static dynamic _scrubValue(dynamic value) {
    if (value is String) {
      return scrubSentryText(value);
    }
    if (value is Map) {
      final stringKeyed = <String, dynamic>{};
      for (final entry in value.entries) {
        stringKeyed[entry.key.toString()] = entry.value;
      }
      return scrubSentryMap(stringKeyed);
    }
    if (value is List) {
      return value.map(_scrubValue).toList(growable: false);
    }
    return value;
  }

  static Map<String, dynamic> scrubSentryMap(Map<String, dynamic> input) {
    final out = <String, dynamic>{};
    for (final entry in input.entries) {
      if (isSensitiveKey(entry.key)) {
        out[entry.key] = '[REDACTED]';
      } else {
        out[entry.key] = _scrubValue(entry.value);
      }
    }
    return out;
  }

  static FutureOr<SentryEvent?> scrubSentryEvent(SentryEvent event, Hint hint) {
    if (event.message != null) {
      final msg = event.message!;
      event.message = SentryMessage(
        scrubSentryText(msg.formatted),
        template: msg.template == null ? null : scrubSentryText(msg.template!),
        params: msg.params?.map(_scrubValue).toList(growable: false),
      );
    }

    if (event.exceptions != null) {
      for (final ex in event.exceptions!) {
        if (ex.value != null) {
          ex.value = scrubSentryText(ex.value!);
        }
      }
    }

    if (event.request != null) {
      final req = event.request!;
      event.request = SentryRequest(
        url: req.url == null ? null : scrubSentryText(req.url!),
        method: req.method,
        queryString: req.queryString == null
            ? null
            : scrubSentryText(req.queryString!),
        fragment: req.fragment == null ? null : scrubSentryText(req.fragment!),
        apiTarget: req.apiTarget,
      );
    }

    if (event.breadcrumbs != null) {
      final scrubbedCrumbs = <Breadcrumb>[];
      for (final crumb in event.breadcrumbs!) {
        final next = scrubSentryBreadcrumb(crumb, hint);
        if (next != null) {
          scrubbedCrumbs.add(next);
        }
      }
      event.breadcrumbs = scrubbedCrumbs;
    }

    // ignore: deprecated_member_use
    if (event.extra != null) {
      // ignore: deprecated_member_use
      event.extra = scrubSentryMap(event.extra!);
    }

    for (final key in event.contexts.keys.toList(growable: false)) {
      final value = event.contexts[key];
      if (value is Map) {
        event.contexts[key] = _scrubValue(value);
      }
    }

    return event;
  }

  static Breadcrumb? scrubSentryBreadcrumb(Breadcrumb? breadcrumb, Hint hint) {
    if (breadcrumb == null) return null;
    final scrubbedMessage = breadcrumb.message == null
        ? null
        : scrubSentryText(breadcrumb.message!);
    final scrubbedData = breadcrumb.data == null
        ? null
        : scrubSentryMap(breadcrumb.data!);
    return Breadcrumb(
      message: scrubbedMessage,
      timestamp: breadcrumb.timestamp,
      category: breadcrumb.category,
      data: scrubbedData,
      level: breadcrumb.level,
      type: breadcrumb.type,
    );
  }
}
