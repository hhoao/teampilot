const marketplaceQuotaErrorKey = 'marketplace_quota_error';

class MarketplaceCapabilities {
  const MarketplaceCapabilities({
    this.supportsCategory = false,
    this.supportsOccupation = false,
    this.supportsLanguage = false,
    this.supportsSortBy = false,
    this.categoryChoices = const {},
    this.occupationChoices = const {},
    this.languageChoices = const [],
  });

  final bool supportsCategory;
  final bool supportsOccupation;
  final bool supportsLanguage;
  final bool supportsSortBy;

  /// slug -> 展示标签。slug 直接作为 API 参数值。
  final Map<String, String> categoryChoices;
  final Map<String, String> occupationChoices;
  final List<String> languageChoices;

  bool get hasAnyFilter =>
      supportsCategory ||
      supportsOccupation ||
      supportsLanguage ||
      supportsSortBy;
}

class MarketplaceFetchException implements Exception {
  MarketplaceFetchException(this.message, [this.cause]);
  final String message;
  final Object? cause;

  @override
  String toString() => cause != null
      ? 'MarketplaceFetchException: $message ($cause)'
      : 'MarketplaceFetchException: $message';
}

class MarketplaceQuotaException extends MarketplaceFetchException {
  MarketplaceQuotaException(super.message);
}

class MarketplaceAuthException extends MarketplaceFetchException {
  MarketplaceAuthException(super.message);
}
