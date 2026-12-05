import 'package:equatable/equatable.dart';

import 'send_intent.dart';
import 'send_transaction.dart';

class SendState extends Equatable {
  const SendState({this.transactions = const []});

  final List<SendTransaction> transactions;

  bool get isEmpty => transactions.isEmpty;

  /// Rows the thread renders as its own user bubble.
  ///
  /// Edit resends are excluded: the rewind editor already paints the edited
  /// bubble in place, so a tail overlay would duplicate it (and pin the
  /// footer to Starting until the transcript catches up).
  List<SendTransaction> get visible => [
    for (final tx in transactions)
      if (tx.phase.isVisible && tx.intent.origin != SendOrigin.edit) tx,
  ];

  SendTransaction? get head {
    final rows = visible;
    return rows.isEmpty ? null : rows.last;
  }

  SendTransaction? byId(String id) {
    for (final tx in transactions) {
      if (tx.id == id) return tx;
    }
    return null;
  }

  SendState upsert(SendTransaction tx) {
    final next = List<SendTransaction>.of(transactions);
    final index = next.indexWhere((row) => row.id == tx.id);
    if (index < 0) {
      next.add(tx);
    } else {
      next[index] = tx;
    }
    return SendState(transactions: List.unmodifiable(next));
  }

  SendState remove(String id) => SendState(
    transactions: List.unmodifiable([
      for (final tx in transactions)
        if (tx.id != id) tx,
    ]),
  );

  SendState replaceAll(Iterable<SendTransaction> rows) =>
      SendState(transactions: List.unmodifiable(rows));

  @override
  List<Object?> get props => [transactions];
}
