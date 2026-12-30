import 'dart:convert';
import 'package:flutter/widgets.dart';
import '../../../models/stellar/journal.dart';
import '../../../models/stellar/network.dart';
import '../../../models/stellar/transaction.dart';
import '../../../models/stellar/values.dart';
import '../../../src/rust/api/stellar_transaction.dart';
import '../../../utils/sensitive_access_guard.dart';
import '../../wallet_vault_service.dart';
import '../account/stellar_account_store.dart';
import '../account/stellar_admission_service.dart';
import '../crypto/stellar_native_crypto.dart';
import '../submission/duplicate_intent_policy.dart';
import '../submission/journal_store.dart';
import '../submission/source_lock.dart';
import 'stellar_intent_service.dart';

/// Create once per user action. Retain across taps and confirmation refreshes.
class StellarSigningCoordinator {
  final String wallet;
  final StellarNetwork network;
  final String source;
  final StellarAccountStore accounts;
  final StellarAdmissionService admission;
  final String intentId = StellarIntentService.newId();
  final int _session = WalletVaultService.generation;
  final Object _generation;
  final JournalStore _journal;
  bool _attempted = false;
  StellarSigningCoordinator({
    required this.wallet,
    required this.network,
    required this.source,
    required this.accounts,
    required this.admission,
  }) : _generation = accounts.capture(wallet),
       _journal = JournalStore(accounts, wallet, network);

  Future<JournalIdentity?> confirmAndPersist({
    required BuildContext context,
    required StellarSummary request,
    required bool acknowledgedNoMemo,
    required Future<StellarEvidence> Function() refresh,
    required Future<bool> Function(StellarReview) confirm,
  }) async {
    bool current() =>
        context.mounted &&
        _journal.sessionActive &&
        !WalletVaultService.isLocked &&
        WalletVaultService.generation == _session &&
        admission.matchesWallet(wallet) &&
        admission.canTransact(network);
    void check() {
      if (!current()) {
        throw StateError('Stellar session unavailable');
      }
    }

    check();
    if (_attempted) throw StateError('Stellar intent already used');
    JournalIdentity? persisted;
    final block = await SourceLock().run(
      network: network,
      source: source,
      intentId: intentId,
      load: _journal.snapshot,
      signAndPersist: () async {
        check();
        final slot = await accounts.publicStore.read(wallet, network);
        if (slot == null || slot.gAddress != source) {
          throw StateError('Stellar account mismatch');
        }
        final service = StellarIntentService();
        late StellarEvidence latest;
        Future<StellarReview> load(BigInt? expiry) async {
          check();
          final e = latest = await refresh();
          check();
          if (e.source.accountId != source || e.source.network != network) {
            throw StateError('Evidence mismatch');
          }
          final snapshot = await _journal.snapshot();
          final review = service.review(
            intentId: intentId,
            request: request,
            evidence: e,
            now: DateTime.now().toUtc(),
            acknowledgedNoMemo: acknowledgedNoMemo,
            duplicate: false,
            maxTime: expiry,
          );
          check();
          return (
            intent: review.intent,
            flag: review.flag,
            highFee: review.highFee,
            warnDelay: review.warnDelay,
            duplicate: duplicateIntentWarning(review.intent, snapshot.active),
          );
        }

        var review = await load(null);
        var confirmedReserve = latest.ledger.baseReserveStroops;
        while (true) {
          check();
          if (!await confirm(review)) return;
          check();
          if (!context.mounted || !await SensitiveAccessGuard.verify(context)) {
            return;
          }
          check();
          final fresh = await load(review.intent.maxTime);
          if (needsReconfirmation(review, fresh) ||
              (fresh.intent.summary.operation != StellarOperation.payment &&
                  confirmedReserve != latest.ledger.baseReserveStroops)) {
            confirmedReserve = latest.ledger.baseReserveStroops;
            review = fresh;
            continue;
          }
          final i = fresh.intent;
          final d = i.summary.destination;
          const crypto = StellarNativeCrypto();
          if (d != null) {
            final decoded = await crypto.decode(d.address);
            if (decoded.baseAccount != d.baseAccount ||
                decoded.muxedId != d.muxedId) {
              throw StateError('Destination mismatch');
            }
          }
          check();
          final record = await accounts.read(
            wallet,
            slot.index,
            generation: _generation,
          );
          if (record == null) throw StateError('Stellar vault unavailable');
          try {
            check();
            if (record.gAddress != source || _attempted) {
              throw StateError('Invalid signing account');
            }
            final checked = service.review(
              intentId: intentId,
              request: request,
              evidence: latest,
              now: DateTime.now().toUtc(),
              acknowledgedNoMemo: acknowledgedNoMemo,
              duplicate: fresh.duplicate,
              maxTime: i.maxTime,
            );
            if (needsReconfirmation(fresh, checked)) {
              throw StateError('Expired Stellar review');
            }
            _attempted = true;
            final signed = await crypto.sign(
              authorizationStillValid: current,
              intent: stellarIntentDto(i),
              encryptedVault: record.encryptedVault,
              key: record.wrappingKey,
              refreshedSequence: latest.source.sequence.toString(),
              ledgerCloseTime:
                  (latest
                              .ledger
                              .observedLedger
                              .closeTime
                              .millisecondsSinceEpoch ~/
                          1000)
                      .toString(),
            );
            check();
            final id = (
              intentId: intentId,
              network: network,
              source: source,
              sequence: i.sequence,
              transactionHash: signed.hashHex,
              summary: i.summary,
            );
            final now = DateTime.now().toUtc();
            await _journal.insert(
              JournalEntry(
                identity: id,
                envelopeXdr: base64Encode(signed.envelope),
                maxTime: i.maxTime,
                state: JournalState.pending,
                attempts: const [],
                createdAt: now,
                updatedAt: now,
              ),
            );
            check();
            persisted = id;
            return;
          } finally {
            record.wipe();
          }
        }
      },
    );
    if (block != null) throw StateError('Stellar source blocked: $block');
    return persisted;
  }
}

StellarIntentDto stellarIntentDto(StellarTransactionIntent i) {
  final s = i.summary;
  final asset = s.asset;
  return StellarIntentDto(
    network: StellarNetworkDto.values.byName(i.network.name),
    source: i.source,
    sequence: i.sequence.toString(),
    feePerOperation: i.feePerOperation.toString(),
    confirmedMaxFee: i.confirmedMaxFee.toString(),
    maxTime: i.maxTime.toString(),
    memoKind: StellarMemoKindDto.values.byName(s.memo.type.name),
    memoValue: s.memo.value,
    operation: StellarOperationDto(
      kind: StellarOperationKindDto.values.byName(s.operation.name),
      destination: s.destination?.address,
      asset: asset is IssuedAsset
          ? StellarIssuedDto(code: asset.code, issuer: asset.issuer)
          : null,
      units: s.amountOrLimit.toString(),
      destAsset: null,
      destMin: null,
      path: const [],
    ),
  );
}

/// Never trust bytes received from the network or a different wallet journal.
Future<String> verifyJournalEntry(JournalEntry entry) async {
  final id = entry.identity;
  final expected = stellarIntentDto((
    intentId: id.intentId,
    network: id.network,
    source: id.source,
    sequence: id.sequence,
    feePerOperation: BigInt.zero,
    confirmedMaxFee: BigInt.zero,
    maxTime: entry.maxTime,
    summary: id.summary,
  ));
  return verifyStellarJournalEntry(
    intent: expected,
    envelope: base64Decode(entry.envelopeXdr),
    expectedHash: id.transactionHash,
  );
}
