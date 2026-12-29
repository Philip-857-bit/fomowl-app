import '../../../../models/stellar/journal.dart';
import '../../../../models/stellar/network.dart';
import '../codecs/schema.dart';
import '../stellar_http_transport.dart';

extension StellarTransactionClient on StellarHttpTransport {
  Future<Wire> submit(JournalEntry entry) => call(
    entry.identity.network,
    'postSubmit',
    fields: {
      'expectedTransactionHash': entry.identity.transactionHash,
      'envelopeXdr': entry.envelopeXdr,
      'intentId': entry.identity.intentId,
    },
  );
  Future<Wire> transaction(StellarNetwork n, String hash) =>
      call(n, 'postTransaction', fields: {'transactionHash': hash});
  Future<Wire> sequenceLookup(
    StellarNetwork n,
    String accountId,
    BigInt sequence,
  ) => call(
    n,
    'postSequenceLookup',
    fields: {'accountId': accountId, 'sequence': sequence.toString()},
  );
}
