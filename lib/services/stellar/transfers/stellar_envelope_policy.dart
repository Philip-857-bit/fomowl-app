import '../../../models/stellar/network.dart';
import '../../../src/rust/api/stellar_envelope.dart';
import '../../../src/rust/api/stellar_transaction.dart';

/// Pinned Soroswap router/aggregator contract IDs allowed for same-chain swaps.
const Map<StellarNetwork, Set<String>> pinnedSoroswapRouters = {
  StellarNetwork.pubnet: {
    'CARVQXFP4JF5ELLXUMQ6DALR346YVGBMQOHB4ENA7SSVXAYABXLBDDC4',
  },
  StellarNetwork.testnet: {},
};

enum StellarEnvelopeMode { general, soroswapOnly, trustlineOnly }

enum StellarSubmitStatus { submitted, pendingUnknown }

class StellarSubmitResult {
  const StellarSubmitResult({required this.hash, required this.status});
  final String hash;
  final StellarSubmitStatus status;
}

final _unsafeDisplayChars = RegExp(
  r'[\u0000-\u001F\u007F-\u009F\u061C\u200B-\u200F\u2028-\u202E\u2060-\u206F\uFEFF]',
);

/// Strips ASCII/C1 controls, zero-width chars, line/paragraph separators, and
/// Unicode bidirectional override/isolate characters from untrusted text.
String sanitizeStellarDisplayText(String raw) =>
    raw.replaceAll(_unsafeDisplayChars, '');

StellarEnvelopePolicyDto buildStellarEnvelopePolicy({
  required StellarNetwork network,
  required String expectedSource,
  StellarEnvelopeMode mode = StellarEnvelopeMode.general,
  int? nowUnixSeconds,
}) {
  final now =
      nowUnixSeconds ?? DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
  final allowedOps = switch (mode) {
    StellarEnvelopeMode.trustlineOnly => const [
      StellarAllowedOpDto.changeTrust,
    ],
    StellarEnvelopeMode.soroswapOnly => const [
      StellarAllowedOpDto.invokeHostFunction,
      StellarAllowedOpDto.extendFootprintTtl,
      StellarAllowedOpDto.restoreFootprint,
      StellarAllowedOpDto.pathPaymentStrictSend,
    ],
    StellarEnvelopeMode.general => const [
      StellarAllowedOpDto.createAccount,
      StellarAllowedOpDto.payment,
      StellarAllowedOpDto.pathPaymentStrictSend,
      StellarAllowedOpDto.pathPaymentStrictReceive,
      StellarAllowedOpDto.changeTrust,
      StellarAllowedOpDto.invokeHostFunction,
    ],
  };
  return StellarEnvelopePolicyDto(
    network: network == StellarNetwork.testnet
        ? StellarNetworkDto.testnet
        : StellarNetworkDto.pubnet,
    expectedSource: expectedSource,
    maxFee: switch (mode) {
      StellarEnvelopeMode.trustlineOnly => 1000000,
      StellarEnvelopeMode.soroswapOnly => 20000000,
      StellarEnvelopeMode.general => 5000000,
    },
    maxOperations: mode == StellarEnvelopeMode.trustlineOnly ? 1 : 10,
    allowedOps: allowedOps,
    requireTxSource: true,
    requireTimeBounds: true,
    nowUnix: BigInt.from(now),
    maxValiditySecs: BigInt.from(
      mode == StellarEnvelopeMode.general ? 3600 : 600,
    ),
    allowV2Preconditions: false,
  );
}

/// Enforces host-side Stellar signing rules on top of `owllet-core`'s summary.
void validateHostEnvelopeSummary(
  StellarEnvelopeSummaryDto summary, {
  required StellarNetwork network,
  StellarEnvelopeMode mode = StellarEnvelopeMode.general,
  String? expectedTrustlineAsset,
}) {
  if (summary.hasUnrecognizedArgs) {
    throw StateError('Transaction contains unrecognized Soroban arguments.');
  }
  if (mode == StellarEnvelopeMode.trustlineOnly) {
    if (summary.operations.length != 1) {
      throw StateError(
        'Trustline transaction must contain exactly one operation.',
      );
    }
    final op = summary.operations.single;
    if (op.kind != 'ChangeTrust') {
      throw StateError(
        'Trustline transaction must be a ChangeTrust operation.',
      );
    }
    if (expectedTrustlineAsset == null ||
        expectedTrustlineAsset.trim().isEmpty ||
        op.asset != expectedTrustlineAsset.trim()) {
      throw StateError('Trustline asset does not match the quoted buy asset.');
    }
    final limit = BigInt.tryParse(op.amount ?? '') ?? BigInt.zero;
    if (limit <= BigInt.zero) {
      throw StateError('Trustline limit must be positive.');
    }
    return;
  }

  final allowedRouters = pinnedSoroswapRouters[network] ?? const <String>{};
  var sawSorobanCall = false;
  for (final op in summary.operations) {
    if (op.kind == 'InvokeHostFunction') {
      if (op.hostFunctionKind != 'InvokeContract') {
        throw StateError('Only Soroban InvokeContract calls are permitted.');
      }
      sawSorobanCall = true;
      if (mode == StellarEnvelopeMode.soroswapOnly) {
        final addr = op.contractAddress?.trim() ?? '';
        if (!allowedRouters.contains(addr)) {
          throw StateError('Contract address is not a pinned Soroswap router.');
        }
      }
      for (final auth in op.sorobanAuth) {
        for (final inv in auth.invocations) {
          if (inv.kind != 'InvokeContract') {
            throw StateError('Disallowed Soroban auth invocation kind.');
          }
          if (mode == StellarEnvelopeMode.soroswapOnly &&
              inv.depth == 0 &&
              auth.usesSourceAccount &&
              !allowedRouters.contains(inv.contractAddress?.trim() ?? '')) {
            throw StateError(
              'Soroban auth root is not a pinned Soroswap router.',
            );
          }
        }
      }
    } else if (mode == StellarEnvelopeMode.soroswapOnly &&
        op.kind == 'PathPaymentStrictSend' &&
        op.destination != summary.txSource) {
      throw StateError('Swap path payment must return funds to the signer.');
    }
  }
  if (mode == StellarEnvelopeMode.soroswapOnly && !sawSorobanCall) {
    throw StateError('Soroswap envelope must invoke a pinned Soroswap router.');
  }
}

/// Builds a human-readable confirmation summary strictly from `owllet-core`'s
/// single-parser envelope summary (never from backend quote claims).
String formatEnvelopeReview(
  StellarEnvelopeSummaryDto summary, {
  required String title,
}) {
  final netLabel = summary.network == StellarNetworkDto.testnet
      ? 'Stellar Testnet'
      : 'Stellar Mainnet';
  final feeXlm = (summary.fee / 1e7)
      .toStringAsFixed(7)
      .replaceFirst(RegExp(r'\.?0+$'), '');
  final buf = StringBuffer()
    ..writeln(sanitizeStellarDisplayText(title))
    ..writeln('Network: $netLabel')
    ..writeln('Max fee: $feeXlm XLM')
    ..writeln('Sequence: ${summary.sequence}');
  if (summary.memoKind != StellarMemoKindDto.none &&
      (summary.memoValue?.isNotEmpty ?? false)) {
    buf.writeln(
      'Memo (${summary.memoKind.name}): ${sanitizeStellarDisplayText(summary.memoValue!)}',
    );
  }
  for (var i = 0; i < summary.operations.length; i++) {
    final op = summary.operations[i];
    buf.writeln('\nOp ${i + 1}: ${sanitizeStellarDisplayText(op.kind)}');
    if (op.destination != null) {
      buf.writeln('  To: ${sanitizeStellarDisplayText(op.destination!)}');
    }
    if (op.asset != null) {
      buf.writeln('  Asset: ${sanitizeStellarDisplayText(op.asset!)}');
    }
    if (op.amount != null) buf.writeln('  Amount: ${op.amount} stroops');
    if (op.destAsset != null) {
      buf.writeln('  Dest asset: ${sanitizeStellarDisplayText(op.destAsset!)}');
    }
    if (op.destMin != null) buf.writeln('  Min out: ${op.destMin} stroops');
    if (op.sendMax != null) buf.writeln('  Max send: ${op.sendMax} stroops');
    if (op.destAmount != null) {
      buf.writeln('  Dest amount: ${op.destAmount} stroops');
    }
    if (op.contractAddress != null) {
      buf.writeln(
        '  Contract: ${sanitizeStellarDisplayText(op.contractAddress!)}',
      );
    }
    if (op.contractFunction != null) {
      buf.writeln(
        '  Call: ${sanitizeStellarDisplayText(op.contractFunction!)}',
      );
    }
    for (final arg in op.contractArgsDisplay) {
      buf.writeln('    arg: ${sanitizeStellarDisplayText(arg)}');
    }
    for (final auth in op.sorobanAuth) {
      final who = auth.usesSourceAccount
          ? 'SourceAccount'
          : sanitizeStellarDisplayText(auth.signerAddress ?? 'Unknown');
      buf.writeln('  Auth ($who):');
      for (final inv in auth.invocations) {
        final pad = '    ${'  ' * inv.depth}';
        final fn = sanitizeStellarDisplayText(inv.functionName ?? inv.kind);
        final target = sanitizeStellarDisplayText(inv.contractAddress ?? '-');
        buf.writeln('$pad$fn @ $target');
        for (final arg in inv.argsDisplay) {
          buf.writeln('$pad  arg: ${sanitizeStellarDisplayText(arg)}');
        }
      }
    }
  }
  return buf.toString().trimRight();
}
