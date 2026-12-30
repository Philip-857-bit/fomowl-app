import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/bridge_service.dart';
import 'package:fomowl_wallet/services/runtime_config_service.dart';
import 'package:fomowl_wallet/services/stellar/account/stellar_admission_service.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_xdr_signing_service.dart';
import 'package:fomowl_wallet/src/rust/api/stellar_envelope.dart';
import 'package:fomowl_wallet/src/rust/api/stellar_transaction.dart';

StellarEnvelopeOpSummaryDto _op({
  required String kind,
  String? hostFunctionKind,
  String? contractAddress,
  String? destination,
  String? asset,
  String? destAsset,
  String? amount,
  List<StellarSorobanAuthDto> sorobanAuth = const [],
}) => StellarEnvelopeOpSummaryDto(
  kind: kind,
  authorizedByExpectedSource: true,
  destination: destination,
  asset: asset,
  destAsset: destAsset,
  amount: amount,
  hostFunctionKind: hostFunctionKind,
  contractAddress: contractAddress,
  contractArgsDisplay: const [],
  sorobanAuth: sorobanAuth,
);

StellarEnvelopeSummaryDto _summary({
  StellarNetworkDto network = StellarNetworkDto.pubnet,
  String source = 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
  required List<StellarEnvelopeOpSummaryDto> ops,
  bool hasUnrecognizedArgs = false,
  String? memoValue,
}) => StellarEnvelopeSummaryDto(
  network: network,
  hashHex: 'aa' * 32,
  txSource: source,
  isTxSource: true,
  fee: 100000,
  sequence: '1',
  memoKind: memoValue == null
      ? StellarMemoKindDto.none
      : StellarMemoKindDto.text,
  memoValue: memoValue,
  existingSignatures: 0,
  alreadySignedByExpectedSource: false,
  hasUnrecognizedArgs: hasUnrecognizedArgs,
  hasV2Preconditions: false,
  extraSignersCount: 0,
  operations: ops,
);

void main() {
  const router = 'CARVQXFP4JF5ELLXUMQ6DALR346YVGBMQOHB4ENA7SSVXAYABXLBDDC4';
  const issuer = 'GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN';
  const userG = 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6';
  const otherG = 'GCZJM35NKGVK47BB4SPBDV25477PZYIYPVVG453LPYFNXLS3FGHDXOCM';

  test('F-01: canSignExternal fails closed when disabled or shut down', () {
    final now = DateTime.utc(2026, 12, 30, 10, 0);
    final runtime = RuntimeConfigService.forTesting();
    runtime.setStellarPolicyForTesting(
      checkedAt: now,
      policy: const RuntimePolicySnapshot(
        stellarEnabled: false,
        stellarEmergencyShutdown: false,
      ),
    );
    expect(
      StellarAdmissionService.canSignExternal(
        StellarNetwork.pubnet,
        runtime: runtime,
        now: now,
        nonProduction: false,
      ),
      isFalse,
    );

    runtime.setStellarPolicyForTesting(
      checkedAt: now,
      policy: const RuntimePolicySnapshot(
        stellarEnabled: true,
        stellarEmergencyShutdown: true,
      ),
    );
    expect(
      StellarAdmissionService.canSignExternal(
        StellarNetwork.pubnet,
        runtime: runtime,
        now: now,
        nonProduction: false,
      ),
      isFalse,
    );

    runtime.setStellarPolicyForTesting(
      checkedAt: now,
      policy: const RuntimePolicySnapshot(
        stellarEnabled: true,
        stellarTestnetEnabled: false,
        stellarEmergencyShutdown: false,
      ),
    );
    expect(
      StellarAdmissionService.canSignExternal(
        StellarNetwork.pubnet,
        runtime: runtime,
        now: now,
        nonProduction: false,
      ),
      isTrue,
    );
    expect(
      StellarAdmissionService.canSignExternal(
        StellarNetwork.testnet,
        runtime: runtime,
        now: now,
        nonProduction: true,
      ),
      isFalse,
    );

    runtime.setStellarPolicyForTesting(
      checkedAt: now,
      policy: const RuntimePolicySnapshot(
        stellarEnabled: true,
        stellarEmergencyShutdown: false,
        transfersEnabled: false,
      ),
    );
    expect(
      StellarAdmissionService.canSignExternal(
        StellarNetwork.pubnet,
        runtime: runtime,
        now: now,
        nonProduction: false,
      ),
      isFalse,
    );

    runtime.setStellarPolicyForTesting(
      checkedAt: now,
      policy: const RuntimePolicySnapshot(
        stellarEnabled: true,
        stellarEmergencyShutdown: false,
        transfersEnabled: true,
        maintenanceMode: 'read_only',
      ),
    );
    expect(
      StellarAdmissionService.canSignExternal(
        StellarNetwork.pubnet,
        runtime: runtime,
        now: now,
        nonProduction: false,
      ),
      isFalse,
    );
  });

  test(
    'F-07: trustlineOnly accepts only single positive ChangeTrust for buyAsset',
    () {
      final good = _summary(
        ops: [
          _op(
            kind: 'ChangeTrust',
            asset: 'USDC:$issuer',
            amount: '9223372036854775807',
          ),
        ],
      );
      expect(
        () => validateHostEnvelopeSummary(
          good,
          network: StellarNetwork.pubnet,
          mode: StellarEnvelopeMode.trustlineOnly,
          expectedTrustlineAsset: 'USDC:$issuer',
        ),
        returnsNormally,
      );

      final wrongAsset = _summary(
        ops: [_op(kind: 'ChangeTrust', asset: 'FAKE:$issuer', amount: '100')],
      );
      expect(
        () => validateHostEnvelopeSummary(
          wrongAsset,
          network: StellarNetwork.pubnet,
          mode: StellarEnvelopeMode.trustlineOnly,
          expectedTrustlineAsset: 'USDC:$issuer',
        ),
        throwsStateError,
      );

      final payment = _summary(
        ops: [_op(kind: 'Payment', destination: otherG, amount: '1000')],
      );
      expect(
        () => validateHostEnvelopeSummary(
          payment,
          network: StellarNetwork.pubnet,
          mode: StellarEnvelopeMode.trustlineOnly,
          expectedTrustlineAsset: 'USDC:$issuer',
        ),
        throwsStateError,
      );
    },
  );

  test(
    'F-08: soroswapOnly rejects missing router call, testnet InvokeHostFunction, and foreign PathPayment',
    () {
      final paymentOnly = _summary(
        ops: [
          _op(
            kind: 'PathPaymentStrictSend',
            destination: otherG,
            amount: '1000',
          ),
        ],
      );
      expect(
        () => validateHostEnvelopeSummary(
          paymentOnly,
          network: StellarNetwork.pubnet,
          mode: StellarEnvelopeMode.soroswapOnly,
        ),
        throwsStateError,
      );

      final pinnedCall = _summary(
        ops: [
          _op(
            kind: 'InvokeHostFunction',
            hostFunctionKind: 'InvokeContract',
            contractAddress: router,
          ),
        ],
      );
      expect(
        () => validateHostEnvelopeSummary(
          pinnedCall,
          network: StellarNetwork.pubnet,
          mode: StellarEnvelopeMode.soroswapOnly,
        ),
        returnsNormally,
      );

      // Testnet allowlist is empty -> must fail closed for InvokeHostFunction.
      expect(
        () => validateHostEnvelopeSummary(
          pinnedCall,
          network: StellarNetwork.testnet,
          mode: StellarEnvelopeMode.soroswapOnly,
        ),
        throwsStateError,
      );

      // Even alongside a valid router call, PathPayment to another account fails.
      final mixedForeign = _summary(
        ops: [
          _op(
            kind: 'InvokeHostFunction',
            hostFunctionKind: 'InvokeContract',
            contractAddress: router,
          ),
          _op(
            kind: 'PathPaymentStrictSend',
            destination: otherG,
            amount: '100',
          ),
        ],
      );
      expect(
        () => validateHostEnvelopeSummary(
          mixedForeign,
          network: StellarNetwork.pubnet,
          mode: StellarEnvelopeMode.soroswapOnly,
        ),
        throwsStateError,
      );
    },
  );

  test(
    'F-10: sanitizer strips U+2028/2029, NEL, zero-width, and sanitizes asset codes',
    () {
      const hostile =
          'USDC\u2028Op 2: Payment\u0085To: $otherG\u200B\uFEFF\u202E';
      final clean = sanitizeStellarDisplayText(hostile);
      expect(clean.contains('\u2028'), isFalse);
      expect(clean.contains('\u0085'), isFalse);
      expect(clean.contains('\u200B'), isFalse);
      expect(clean.contains('\uFEFF'), isFalse);
      expect(clean.contains('\u202E'), isFalse);

      final review = formatEnvelopeReview(
        _summary(
          ops: [
            _op(
              kind: 'Payment',
              destination: userG,
              asset: 'US\u2028DC:$issuer',
              destAsset: 'X\u200BL\u0085M',
              amount: '10000000',
            ),
          ],
          memoValue: 'hi\u2029fake',
        ),
        title: 'Review',
      );
      expect(review.contains('\u2028'), isFalse);
      expect(review.contains('\u2029'), isFalse);
      expect(review.contains('\u200B'), isFalse);
      expect(review.contains('\u0085'), isFalse);
      expect(review.contains('USDC:$issuer'), isTrue);
    },
  );

  test(
    'F-02: BridgeService.parseSteps honors memoRequired: true on stellar-transfer steps',
    () {
      final stepsMissingMemo = BridgeService.parseSteps([
        {
          'id': 'centiiv_stellar_deposit',
          'description': 'Send USDC',
          'items': [
            {
              'data': {
                'chainType': 'stellar-transfer',
                'chainId': 1480000000,
                'to': userG,
                'amount': '10000000',
                'asset': 'USDC:$issuer',
                'memo': '',
                'memoRequired': true,
              },
            },
          ],
        },
      ]);
      expect(stepsMissingMemo.where((s) => s.isStellarTransfer), isEmpty);

      final stepsWithMemo = BridgeService.parseSteps([
        {
          'id': 'centiiv_stellar_deposit',
          'description': 'Send USDC',
          'items': [
            {
              'data': {
                'chainType': 'stellar-transfer',
                'chainId': 1480000000,
                'to': userG,
                'amount': '10000000',
                'asset': 'USDC:$issuer',
                'memo': '12345',
                'memoRequired': true,
              },
            },
          ],
        },
      ]);
      expect(stepsWithMemo.where((s) => s.isStellarTransfer).length, 1);
      expect(stepsWithMemo.single.stellarMemo, '12345');
    },
  );
}
