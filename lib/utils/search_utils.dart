class SearchUtils {
  /// Extracts possible acronyms / shorthand representations from an item [name].
  ///
  /// For example:
  /// - "Dalton House Hand Wash Sweet Rose 500ml" produces ["dhhwsr5", "dhhwsr5m"]
  /// - "Coca-Cola 2L Bottle" produces ["cc2b", "cc2lb"]
  static List<String> extractAcronyms(String name) {
    if (name.trim().isEmpty) return const [];

    final Set<String> acronyms = {};

    // 1. Standard word split (splitting by non-alphanumeric characters and whitespace)
    final words1 = name
        .split(RegExp(r'[^a-zA-Z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words1.isNotEmpty) {
      final acr1 = words1.map((w) => w[0]).join().toLowerCase();
      acronyms.add(acr1);
    }

    // 2. Fine-grained split (also splitting camelCase and digit-to-letter / letter-to-digit boundaries)
    // e.g. "HandWash 500ml" -> "Hand", "Wash", "500", "ml" -> "HW5M"
    final words2 = name
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(RegExp(r'([0-9])([a-zA-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(RegExp(r'([a-zA-Z])([0-9])'), (m) => '${m[1]} ${m[2]}')
        .split(RegExp(r'[^a-zA-Z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words2.isNotEmpty) {
      final acr2 = words2.map((w) => w[0]).join().toLowerCase();
      acronyms.add(acr2);
    }

    return acronyms.toList();
  }

  /// Determines whether an inventory item (given its [name] and optional [itemCode])
  /// matches the given search [query].
  ///
  /// Supports:
  /// 1. Direct case-insensitive substring search in item name or item code.
  /// 2. Shorthand / acronym search matching the first letters of words in the item name
  ///    (e.g., 'DHHWSR5' searches for 'Dalton House Hand Wash Sweet Rose 500ml').
  /// 3. Multi-token queries where every token matches either name, code, or shorthand.
  static bool matchesSearch({
    required String? name,
    String? itemCode,
    required String query,
  }) {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty) return true;

    final lowerQuery = trimmedQuery.toLowerCase();
    final lowerName = (name ?? '').toLowerCase();
    final lowerCode = (itemCode ?? '').toLowerCase();

    // 1. Direct contains match on name or itemCode
    if (lowerName.contains(lowerQuery) || lowerCode.contains(lowerQuery)) {
      return true;
    }

    // 2. Direct shorthand match on compact query (e.g. "DHHWSR5" or "D-H-H-W-S-R-5")
    final compactQuery = trimmedQuery.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    final acronyms = extractAcronyms(name ?? '');

    if (compactQuery.isNotEmpty) {
      for (final acr in acronyms) {
        if (acr.contains(compactQuery)) {
          return true;
        }
      }
    }

    // 3. Multi-token match: each space-separated token in query must match
    // either name substring, code substring, or acronym substring.
    final tokens = trimmedQuery
        .split(RegExp(r'\s+'))
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toList();

    if (tokens.length > 1) {
      final allTokensMatch = tokens.every((token) {
        if (lowerName.contains(token) || lowerCode.contains(token)) {
          return true;
        }
        final compactToken = token.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
        if (compactToken.isNotEmpty) {
          for (final acr in acronyms) {
            if (acr.contains(compactToken)) {
              return true;
            }
          }
        }
        return false;
      });

      if (allTokensMatch) {
        return true;
      }
    }

    return false;
  }
}
