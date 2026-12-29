import 'dart:convert';
import 'dart:io';
import 'package:fomowl_wallet/models/stellar/values.dart';

final preflight =
    (jsonDecode(
              File(
                'test/fixtures/stellar/acceptance/memo/preflight.json',
              ).readAsStringSync(),
            )['cases']
            as List)
        .cast<Map<String, dynamic>>();
StellarDestination parsedDestination(String value) => value.startsWith('M')
    ? StellarDestination.muxed(
        value,
        'GBAW5XGWORWVFE2XTJYDTLDHXTY2Q2MO73HYCGB3XMFMQ562Q2W2GJQX',
        '420',
      )
    : StellarDestination.account(value);
MemoInput parsedMemo(dynamic m, [String? origin]) => MemoInput(
  StellarMemoType.values.byName(m?['type'] ?? 'none'),
  m?['value'] ?? '',
  switch (origin) {
    'qr' => MemoOrigin.qr,
    'payment_request' => MemoOrigin.paymentRequest,
    'provider_instruction' => MemoOrigin.provider,
    _ => MemoOrigin.manual,
  },
);
