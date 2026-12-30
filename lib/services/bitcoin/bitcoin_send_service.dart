import '../../models/bitcoin_account_state.dart';
import '../../models/bitcoin_network_data.dart';
import '../../models/bitcoin_wallet_balance.dart';
import '../../src/rust/api/bitcoin_single_key.dart';
import '../../src/rust/api/bitcoin_transaction.dart';
import 'bitcoin_native_crypto.dart';
import 'bitcoin_account_store.dart';
import 'bitcoin_address_allocator.dart';
import 'bitcoin_protected_record.dart';
import 'bitcoin_single_key_record.dart';
import '../storage_service.dart';
import 'bitcoin_network_service.dart';
import 'bitcoin_wallet_service.dart';
import 'bitcoin_submission_journal.dart';

class BitcoinSplitFundsException implements Exception {
  const BitcoinSplitFundsException();
  @override
  String toString() =>
      'Funds are split across Native SegWit and Taproot. One address format must cover the amount and network fee.';
}

/// The SDK can fund this transfer only with inputs excluded by the journal.
class BitcoinPendingInputsException implements Exception {
  const BitcoinPendingInputsException();
  @override
  String toString() => 'Bitcoin funds have an unresolved submission';
}

class BitcoinPreparedTransfer {
  final String walletIdentity;
  final BitcoinProductNetwork network;
  final BitcoinPurpose purpose;
  final BitcoinTransactionPlanDto? _hdPlan;
  final BitcoinSingleKeyPlanDto? singleKeyPlan;

  /// Friendly presentation only; neither field overrides the verified plan.
  final BitcoinFeeTier requestedFeeTier;
  final bool showFeeTier;

  bool get isSingleKey => singleKeyPlan != null;
  BitcoinTransactionPlanDto get plan => _hdPlan!;
  BigInt get recipientTotalSat =>
      singleKeyPlan?.recipientTotalSat ?? _hdPlan!.recipientTotalSat;
  BigInt get feeSat => singleKeyPlan?.feeSat ?? _hdPlan!.feeSat;
  BigInt get changeSat => singleKeyPlan?.changeSat ?? _hdPlan!.changeSat;
  BigInt get feeRateSatVb =>
      singleKeyPlan?.feeRateSatVb ?? _hdPlan!.feeRateSatVb;
  BigInt get estimatedVbytes =>
      singleKeyPlan?.estimatedVbytes ?? _hdPlan!.estimatedVbytes;
  List<BitcoinRecipientDto> get recipients =>
      singleKeyPlan?.recipients ?? _hdPlan!.recipients;
  bool get rbf => singleKeyPlan?.rbf ?? _hdPlan!.rbf;

  BitcoinPreparedTransfer({
    required this.walletIdentity,
    required this.network,
    required this.purpose,
    required BitcoinTransactionPlanDto plan,
    this.requestedFeeTier = BitcoinFeeTier.normal,
    this.showFeeTier = false,
  }) : singleKeyPlan = null,
       _hdPlan = BitcoinTransactionPlanDto(
         account: plan.account,
         unsignedTxHex: plan.unsignedTxHex,
         selectedUtxos: List.unmodifiable(plan.selectedUtxos),
         recipients: List.unmodifiable(plan.recipients),
         changeIndex: plan.changeIndex,
         rbf: plan.rbf,
         feeRateSatVb: plan.feeRateSatVb,
         recipientTotalSat: plan.recipientTotalSat,
         changeSat: plan.changeSat,
         feeSat: plan.feeSat,
         estimatedVbytes: plan.estimatedVbytes,
       );

  BitcoinPreparedTransfer.singleKey({
    required this.walletIdentity,
    required this.network,
    required BitcoinSingleKeyPlanDto singleKeyPlan,
    this.requestedFeeTier = BitcoinFeeTier.normal,
    this.showFeeTier = false,
  }) : purpose = BitcoinPurpose.bip84,
       _hdPlan = null,
       singleKeyPlan = BitcoinSingleKeyPlanDto(
         account: singleKeyPlan.account,
         unsignedTxHex: singleKeyPlan.unsignedTxHex,
         selectedUtxos: List.unmodifiable(singleKeyPlan.selectedUtxos),
         recipients: List.unmodifiable(singleKeyPlan.recipients),
         rbf: singleKeyPlan.rbf,
         feeRateSatVb: singleKeyPlan.feeRateSatVb,
         recipientTotalSat: singleKeyPlan.recipientTotalSat,
         changeSat: singleKeyPlan.changeSat,
         feeSat: singleKeyPlan.feeSat,
         estimatedVbytes: singleKeyPlan.estimatedVbytes,
       );
}

class BitcoinSendService {
  final BitcoinWalletApi wallet;
  final BitcoinNetworkApi network;
  final BitcoinCryptoApi crypto;
  final BitcoinAccountStore store;
  BitcoinSendService({
    BitcoinWalletApi? wallet,
    BitcoinNetworkApi? network,
    BitcoinCryptoApi? crypto,
    BitcoinAccountStore? store,
  }) : wallet = wallet ?? BitcoinWalletService(),
       network = network ?? BitcoinNetworkService(),
       crypto = crypto ?? const NativeBitcoinCrypto(),
       store = store ?? StorageService().bitcoinAccounts;

  Future<List<BitcoinUtxoDto>> ownedInputs(
    BitcoinWalletSnapshot snapshot,
    BitcoinPurpose purpose, {
    Set<String> reserved = const {},
  }) async {
    final inputs = <BitcoinUtxoDto>[];
    final outpoints = <String>{};
    for (final utxo in snapshot.discovery.utxos) {
      if (!outpoints.add(utxo.outpoint)) {
        throw StateError('Duplicate Bitcoin outpoint');
      }
      if (reserved.contains(utxo.outpoint)) continue;
      final owner = snapshot.discovery.ownership[utxo.address];
      if (owner == null) throw StateError('Unknown Bitcoin UTXO ownership');
      if (snapshot.discovery.state.accounts[owner.account.purpose]?.metadata !=
          owner.account) {
        throw StateError('Bitcoin UTXO account identity mismatch');
      }
      if (owner.account.purpose != purpose) continue;
      final script = await crypto.deriveScript(
        owner.account,
        owner.keychain,
        owner.addressIndex,
      );
      if (script.toLowerCase() != utxo.scriptPubkeyHex.toLowerCase()) {
        throw StateError('Bitcoin UTXO ownership mismatch');
      }
      inputs.add(
        BitcoinUtxoDto(
          txid: utxo.txid,
          vout: utxo.vout,
          valueSat: utxo.valueSats,
          scriptPubkeyHex: script,
          keychain: NativeBitcoinCrypto.keychainDto(owner.keychain),
          addressIndex: owner.addressIndex,
        ),
      );
    }
    return inputs;
  }

  Future<BitcoinPurpose> selectPurpose(
    BitcoinWalletSnapshot snapshot,
    String recipient,
    BigInt amount,
    BigInt feeRate, {
    bool rbf = true,
    bool Function()? isCurrent,
    Set<String> reserved = const {},
  }) async {
    var fundedFormats = 0;
    var total = BigInt.zero;
    for (final purpose in BitcoinPurpose.values) {
      final state = snapshot.discovery.state.accounts[purpose];
      if (state == null) continue;
      final inputs = await ownedInputs(snapshot, purpose, reserved: reserved);
      if (inputs.isEmpty) continue;
      fundedFormats++;
      total += inputs.fold(BigInt.zero, (sum, input) => sum + input.valueSat);
      if (isCurrent?.call() == false) {
        throw StateError('Bitcoin wallet context changed');
      }
      try {
        await crypto.plan(
          state.metadata,
          inputs,
          [BitcoinRecipientDto(address: recipient, amountSat: amount)],
          feeRate,
          state.nextInternal,
          rbf,
        );
        if (isCurrent?.call() == false) {
          throw StateError('Bitcoin wallet context changed');
        }
        return purpose;
      } catch (error) {
        if (error != 'Insufficient Bitcoin funds') rethrow;
      }
    }
    if (reserved.isNotEmpty) {
      // Ask the same SDK planner whether the reservation, rather than balance or
      // fees, is the blocker. Never use the diagnostic plan for signing.
      var fundableWithoutReservations = false;
      try {
        await selectPurpose(
          snapshot,
          recipient,
          amount,
          feeRate,
          rbf: rbf,
          isCurrent: isCurrent,
        );
        fundableWithoutReservations = true;
      } on BitcoinSplitFundsException {
        // Even unrestricted funds cannot be combined across purposes.
      } on StateError catch (error) {
        if (error.message !=
            'Insufficient Bitcoin funds including network fee') {
          rethrow;
        }
      }
      if (fundableWithoutReservations) {
        throw const BitcoinPendingInputsException();
      }
    }
    if (fundedFormats > 1 && total >= amount) {
      throw const BitcoinSplitFundsException();
    }
    throw StateError('Insufficient Bitcoin funds including network fee');
  }

  Future<BitcoinPreparedTransfer> prepareTransfer(
    String identity,
    BitcoinProductNetwork productNetwork,
    String recipient,
    BigInt amount, {
    BitcoinPurpose? purpose,
    BitcoinFeeTier feeTier = BitcoinFeeTier.normal,
    bool feeTierWasSelected = false,
    bool rbf = true,
    bool Function()? isCurrent,
  }) async {
    void check() {
      if (isCurrent?.call() == false) {
        throw StateError('Bitcoin wallet context changed');
      }
    }

    check();
    final snapshot = await wallet.refresh(
      identity,
      productNetwork,
      force: true,
      isCurrent: isCurrent,
    );
    final state = snapshot.discovery.state;
    if (state.walletIdentity.toLowerCase() != identity.toLowerCase() ||
        state.network != productNetwork) {
      throw StateError('Bitcoin account identity mismatch');
    }
    final fees = await network.fetchFeeRates(productNetwork);
    final reserved = await BitcoinSubmissionJournal(
      store,
    ).reserved(identity, productNetwork);
    check();
    final single = snapshot.discovery.singleKeyAccount;
    if (single != null) {
      final dto = _singleKeyAccountDto(single);
      final expectedScript = (await bitcoinSingleKeyScriptPubkey(
        account: dto,
      )).toLowerCase();
      final inputs = await _singleKeyInputs(
        snapshot,
        expectedScript,
        reserved: reserved,
      );
      check();
      final plan = await planBitcoinSingleKeyTransfer(
        account: dto,
        utxos: inputs,
        recipients: [
          BitcoinRecipientDto(address: recipient, amountSat: amount),
        ],
        feeRateSatVb: fees.rate(feeTier),
        rbf: rbf,
      );
      check();
      return BitcoinPreparedTransfer.singleKey(
        walletIdentity: identity,
        network: productNetwork,
        singleKeyPlan: plan,
        requestedFeeTier: feeTier,
        showFeeTier: feeTierWasSelected && fees.hasDistinctTiers,
      );
    }
    final selectedPurpose =
        purpose ??
        await selectPurpose(
          snapshot,
          recipient,
          amount,
          fees.rate(feeTier),
          rbf: rbf,
          isCurrent: isCurrent,
          reserved: reserved,
        );
    final account = state.accounts[selectedPurpose]?.metadata;
    if (account == null) {
      throw StateError('Bitcoin address format is unavailable');
    }
    final inputs = await ownedInputs(
      snapshot,
      selectedPurpose,
      reserved: reserved,
    );
    check();
    final change = await BitcoinAddressAllocator(store: store, crypto: crypto)
        .reserveChange(
          BitcoinAccountSlot(
            walletIdentity: identity,
            network: productNetwork,
            accountIndex: state.accountIndex,
            purpose: selectedPurpose,
          ),
        );
    if (change.account != account) {
      throw StateError('Bitcoin change account identity mismatch');
    }
    check();
    final plan = await crypto.plan(
      account,
      inputs,
      [BitcoinRecipientDto(address: recipient, amountSat: amount)],
      fees.rate(feeTier),
      change.addressIndex,
      rbf,
    );
    check();
    return BitcoinPreparedTransfer(
      walletIdentity: identity,
      network: productNetwork,
      purpose: selectedPurpose,
      plan: plan,
      requestedFeeTier: feeTier,
      showFeeTier: feeTierWasSelected && fees.hasDistinctTiers,
    );
  }

  /// Ask the SDK for fundable amounts. This does not implement fees, dust or weight rules.
  Future<BigInt> maximumAmount(
    String identity,
    BitcoinProductNetwork productNetwork,
    String recipient, {
    BitcoinFeeTier feeTier = BitcoinFeeTier.normal,
    bool Function()? isCurrent,
  }) async {
    final snapshot = await wallet.refresh(
      identity,
      productNetwork,
      force: true,
      isCurrent: isCurrent,
    );
    final fees = await network.fetchFeeRates(productNetwork);
    final reserved = await BitcoinSubmissionJournal(
      store,
    ).reserved(identity, productNetwork);
    final single = snapshot.discovery.singleKeyAccount;
    if (single != null) {
      return _maximumSingleKeyAmount(
        snapshot,
        single,
        recipient,
        fees.rate(feeTier),
        reserved: reserved,
        isCurrent: isCurrent,
      );
    }
    for (final purpose in BitcoinPurpose.values) {
      final state = snapshot.discovery.state.accounts[purpose];
      if (state == null) continue;
      final inputs = await ownedInputs(snapshot, purpose, reserved: reserved);
      final available = inputs.fold(
        BigInt.zero,
        (sum, input) => sum + input.valueSat,
      );
      if (available == BigInt.zero) continue;
      Future<BitcoinTransactionPlanDto?> probe(BigInt amount) async {
        if (isCurrent?.call() == false) {
          throw StateError('Bitcoin wallet context changed');
        }
        try {
          return await crypto.plan(
            state.metadata,
            inputs,
            [BitcoinRecipientDto(address: recipient, amountSat: amount)],
            fees.rate(feeTier),
            state.nextInternal,
            true,
          );
        } catch (error) {
          if (error != 'Insufficient Bitcoin funds') rethrow;
          return null;
        }
      }

      var lower = BigInt.one;
      var upper = available;
      BigInt? maximum;
      // Ask the SDK on each probe. Dust is the lower boundary; insufficient
      // funds is the upper boundary. No consensus threshold is copied here.
      while (lower <= upper) {
        final middle = (lower + upper) >> 1;
        BitcoinTransactionPlanDto? plan;
        try {
          plan = await probe(middle);
        } catch (error) {
          if (error != 'Dust Bitcoin recipient') rethrow;
          lower = middle + BigInt.one;
          continue;
        }
        if (plan == null) {
          upper = middle - BigInt.one;
        } else {
          maximum = middle;
          lower = middle + BigInt.one;
        }
      }
      if (maximum == null) continue;
      if (isCurrent?.call() == false) {
        throw StateError('Bitcoin wallet context changed');
      }
      return maximum;
    }
    throw StateError('Insufficient Bitcoin funds including network fee');
  }

  static BitcoinSingleKeyAccountDto _singleKeyAccountDto(
    BitcoinSingleKeyMetadata single,
  ) => BitcoinSingleKeyAccountDto(
    network: NativeBitcoinCrypto.networkDto(single.network),
    address: single.address,
    publicKeyHex: single.publicKeyHex,
  );

  Future<List<BitcoinSingleKeyUtxoDto>> _singleKeyInputs(
    BitcoinWalletSnapshot snapshot,
    String expectedScript, {
    Set<String> reserved = const {},
  }) async {
    final inputs = <BitcoinSingleKeyUtxoDto>[];
    final outpoints = <String>{};
    for (final utxo in snapshot.discovery.utxos) {
      if (!outpoints.add(utxo.outpoint)) {
        throw StateError('Duplicate Bitcoin outpoint');
      }
      if (reserved.contains(utxo.outpoint)) continue;
      if (utxo.scriptPubkeyHex.toLowerCase() != expectedScript) {
        throw StateError('Bitcoin UTXO ownership mismatch');
      }
      inputs.add(
        BitcoinSingleKeyUtxoDto(
          txid: utxo.txid,
          vout: utxo.vout,
          valueSat: utxo.valueSats,
          scriptPubkeyHex: expectedScript,
        ),
      );
    }
    return inputs;
  }

  Future<BigInt> _maximumSingleKeyAmount(
    BitcoinWalletSnapshot snapshot,
    BitcoinSingleKeyMetadata single,
    String recipient,
    BigInt feeRate, {
    Set<String> reserved = const {},
    bool Function()? isCurrent,
  }) async {
    final dto = _singleKeyAccountDto(single);
    final expectedScript = (await bitcoinSingleKeyScriptPubkey(
      account: dto,
    )).toLowerCase();
    final inputs = await _singleKeyInputs(
      snapshot,
      expectedScript,
      reserved: reserved,
    );
    final available = inputs.fold(
      BigInt.zero,
      (sum, input) => sum + input.valueSat,
    );
    if (available == BigInt.zero) {
      throw StateError('Insufficient Bitcoin funds including network fee');
    }
    var lower = BigInt.one;
    var upper = available;
    BigInt? maximum;
    while (lower <= upper) {
      final middle = (lower + upper) >> 1;
      if (isCurrent?.call() == false) {
        throw StateError('Bitcoin wallet context changed');
      }
      try {
        await planBitcoinSingleKeyTransfer(
          account: dto,
          utxos: inputs,
          recipients: [
            BitcoinRecipientDto(address: recipient, amountSat: middle),
          ],
          feeRateSatVb: feeRate,
          rbf: true,
        );
        maximum = middle;
        lower = middle + BigInt.one;
      } catch (error) {
        if (error == 'Dust Bitcoin recipient') {
          lower = middle + BigInt.one;
        } else if (error == 'Insufficient Bitcoin funds') {
          upper = middle - BigInt.one;
        } else {
          rethrow;
        }
      }
    }
    if (maximum == null) {
      throw StateError('Insufficient Bitcoin funds including network fee');
    }
    return maximum;
  }
}
