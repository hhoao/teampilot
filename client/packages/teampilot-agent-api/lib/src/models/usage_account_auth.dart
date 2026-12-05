import 'package:flutter/foundation.dart';

@immutable
final class UsageAccountAuth {
  const UsageAccountAuth({
    required this.account,
    required this.userId,
    required this.token,
    required this.expiresAtMs,
    this.modifiedAtMs = 0,
    this.providerId,
  });

  final String account;
  final String userId;
  final String token;
  final int expiresAtMs;
  final int modifiedAtMs;
  final String? providerId;
}
