import 'package:flutter_test/flutter_test.dart';
import 'package:fomowl_wallet/models/stellar/network.dart';
import 'package:fomowl_wallet/services/stellar/transfers/stellar_xdr_signing_service.dart';
import 'package:fomowl_wallet/src/rust/api/stellar_envelope.dart';
import 'package:fomowl_wallet/src/rust/api/stellar_transaction.dart';

StellarEnvelopeSummaryDto _summary({
  String kind = 'InvokeHostFunction',
  String? hostFunctionKind = 'InvokeContract',
  String? contractAddress =
      'CARVQXFP4JF5ELLXUMQ6DALR346YVGBMQOHB4ENA7SSVXAYABXLBDDC4',
  bool hasUnrecognizedArgs = false,
  String? memoValue,
}) {
  return StellarEnvelopeSummaryDto(
    network: StellarNetworkDto.pubnet,
    hashHex: 'aa' * 32,
    txSource: 'GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6',
    isTxSource: true,
    fee: 1000,
    sequence: '42',
    memoKind: memoValue == null
        ? StellarMemoKindDto.none
        : StellarMemoKindDto.text,
    memoValue: memoValue,
    minTime: BigInt.zero,
    maxTime: BigInt.from(1700000200),
    hasV2Preconditions: false,
    extraSignersCount: 0,
    operations: [
      StellarEnvelopeOpSummaryDto(
        kind: kind,
        sourceOverride: null,
        authorizedByExpectedSource: true,
        destination: null,
        asset: 'USDC:GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN',
        amount: '10000000',
        destAsset: null,
        destMin: null,
        sendMax: null,
        destAmount: null,
        hostFunctionKind: hostFunctionKind,
        contractAddress: contractAddress,
        contractFunction: 'swap_exact_in',
        contractArgsDisplay: const ['i128:10000000'],
        sorobanAuth: const [
          StellarSorobanAuthDto(
            usesSourceAccount: true,
            signerAddress: null,
            invocations: [
              StellarSorobanInvocationDto(
                kind: 'InvokeContract',
                depth: 0,
                contractAddress:
                    'CARVQXFP4JF5ELLXUMQ6DALR346YVGBMQOHB4ENA7SSVXAYABXLBDDC4',
                functionName: 'swap_exact_in',
                argsDisplay: ['i128:10000000'],
              ),
              StellarSorobanInvocationDto(
                kind: 'InvokeContract',
                depth: 1,
                contractAddress:
                    'CCW67TSZV3SSS2HXMBQ5JFGCKJNXKZM7UQUWUZPUTHXSTZLEO7SJMI75',
                functionName: 'transfer',
                argsDisplay: ['i128:10000000'],
              ),
            ],
          ),
        ],
        extendTo: null,
      ),
    ],
    existingSignatures: 0,
    alreadySignedByExpectedSource: false,
    hasUnrecognizedArgs: hasUnrecognizedArgs,
  );
}

void main() {
  test('sanitizeStellarDisplayText strips control and bidi characters', () {
    expect(
      sanitizeStellarDisplayText('pay\n\u202E100\u2066USDC\u0007\u007F'),
      'pay100USDC',
    );
  });

  test('validateHostEnvelopeSummary enforces all host security rules', () {
    expect(
      () => validateHostEnvelopeSummary(
        _summary(),
        network: StellarNetwork.pubnet,
        mode: StellarEnvelopeMode.soroswapOnly,
      ),
      returnsNormally,
    );
    expect(
      () => validateHostEnvelopeSummary(
        _summary(hasUnrecognizedArgs: true),
        network: StellarNetwork.pubnet,
        mode: StellarEnvelopeMode.general,
      ),
      throwsStateError,
    );
    expect(
      () => validateHostEnvelopeSummary(
        _summary(hostFunctionKind: 'UploadContractWasm'),
        network: StellarNetwork.pubnet,
        mode: StellarEnvelopeMode.general,
      ),
      throwsStateError,
    );
    expect(
      () => validateHostEnvelopeSummary(
        _summary(
          contractAddress:
              'CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABSC4',
        ),
        network: StellarNetwork.pubnet,
        mode: StellarEnvelopeMode.soroswapOnly,
      ),
      throwsStateError,
    );
    expect(
      () => validateHostEnvelopeSummary(
        _summary(),
        network: StellarNetwork.testnet,
        mode: StellarEnvelopeMode.soroswapOnly,
      ),
      throwsStateError,
    );
  });

  test(
    'formatEnvelopeReview displays issuer, sanitized memo, and auth tree',
    () {
      final text = formatEnvelopeReview(
        _summary(memoValue: 'order\u202E-42\n'),
        title: 'Review Swap',
      );
      expect(text, contains('Stellar Mainnet'));
      expect(text, contains('Memo (text): order-42'));
      expect(
        text,
        contains(
          'USDC:GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN',
        ),
      );
      expect(text, contains('Auth (SourceAccount):'));
      expect(
        text,
        contains(
          'transfer @ CCW67TSZV3SSS2HXMBQ5JFGCKJNXKZM7UQUWUZPUTHXSTZLEO7SJMI75',
        ),
      );
    },
  );
}
