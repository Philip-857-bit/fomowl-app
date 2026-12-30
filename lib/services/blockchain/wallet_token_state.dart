import '../../models/token.dart';

class WalletTokenState {
  final List<Token> tokens;
  final String source;
  final bool isLoading;
  final bool isStale;
  final DateTime? lastUpdatedAt;
  final String? message;

  const WalletTokenState({
    required this.tokens,
    required this.source,
    required this.isLoading,
    required this.isStale,
    this.lastUpdatedAt,
    this.message,
  });

  WalletTokenState copyWith({
    List<Token>? tokens,
    String? source,
    bool? isLoading,
    bool? isStale,
    DateTime? lastUpdatedAt,
    String? message,
  }) {
    return WalletTokenState(
      tokens: tokens ?? this.tokens,
      source: source ?? this.source,
      isLoading: isLoading ?? this.isLoading,
      isStale: isStale ?? this.isStale,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      message: message ?? this.message,
    );
  }
}
