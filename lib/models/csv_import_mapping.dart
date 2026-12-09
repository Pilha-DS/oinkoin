import 'package:piggybank/models/csv_import_profile.dart';

/// Represents the user-configured mapping of CSV columns to Oinkoin record fields.
///
/// Each field holds the CSV column header name (or null if unmapped).
class CsvImportMapping {
  String? titleColumn;
  String? valueColumn;
  String? datetimeColumn;
  String? categoryColumn;
  String? descriptionColumn;
  String? tagsColumn;
  String? walletColumn;

  /// Column holding a transaction id shared by the two lines of the same
  /// movement (e.g. Nubank's `Identificador`). Used to merge the credit-card
  /// top-up pair instead of importing the money twice.
  String? externalIdColumn;

  /// How the file means its amounts. See [CsvStatementProfile].
  CsvStatementProfile profile;

  /// Wallet that holds credit card charges. Created on demand when an invoice
  /// is imported.
  String cardWalletName;

  /// Wallet that holds investments/caixinhas. Created on demand.
  String investmentWalletName;

  CsvImportMapping({
    this.titleColumn,
    this.valueColumn,
    this.datetimeColumn,
    this.categoryColumn,
    this.descriptionColumn,
    this.tagsColumn,
    this.walletColumn,
    this.externalIdColumn,
    this.profile = CsvStatementProfile.generic,
    this.cardWalletName = defaultCardWalletName,
    this.investmentWalletName = defaultInvestmentWalletName,
  });

  static const String defaultCardWalletName = 'cartoes';
  static const String defaultInvestmentWalletName = 'Caixinha RDB';

  /// All column-to-field entries as a map, keyed by field name.
  Map<String, String?> get asFieldMap => {
        'title': titleColumn,
        'value': valueColumn,
        'datetime': datetimeColumn,
        'category_name': categoryColumn,
        'description': descriptionColumn,
        'tags': tagsColumn,
        'wallet': walletColumn,
        'external_id': externalIdColumn,
      };

  /// Returns the mapped column for a field name, or null.
  String? columnFor(String field) => asFieldMap[field];

  /// Updates the mapping for a given field.
  void setColumn(String field, String? column) {
    switch (field) {
      case 'title':
        titleColumn = column;
        break;
      case 'value':
        valueColumn = column;
        break;
      case 'datetime':
        datetimeColumn = column;
        break;
      case 'category_name':
        categoryColumn = column;
        break;
      case 'description':
        descriptionColumn = column;
        break;
      case 'tags':
        tagsColumn = column;
        break;
      case 'wallet':
        walletColumn = column;
        break;
      case 'external_id':
        externalIdColumn = column;
        break;
    }
  }

  /// Whether the category column is required. Statement/invoice profiles
  /// derive categories from the transaction text, so the column is optional
  /// there.
  bool get requiresCategoryColumn => !profile.derivesCategories;

  /// Whether the minimum required fields are mapped.
  bool get hasMinimumMapping =>
      valueColumn != null &&
      datetimeColumn != null &&
      (categoryColumn != null || !requiresCategoryColumn);

  /// Field keys in display order.
  static const List<String> fieldOrder = [
    'title',
    'value',
    'datetime',
    'category_name',
    'description',
    'tags',
    'wallet',
    'external_id',
  ];

  /// Human-readable names for each field.
  static const Map<String, String> fieldLabels = {
    'title': 'Title',
    'value': 'Amount',
    'datetime': 'Date/Time',
    'category_name': 'Category',
    'description': 'Description',
    'tags': 'Tags',
    'wallet': 'Wallet',
    'external_id': 'Transaction ID',
  };

  /// Whether every field is unmapped.
  bool get isEmpty =>
      titleColumn == null &&
      valueColumn == null &&
      datetimeColumn == null &&
      categoryColumn == null &&
      descriptionColumn == null &&
      tagsColumn == null &&
      walletColumn == null &&
      externalIdColumn == null;

  Map<String, dynamic> toJson() => {
        ...asFieldMap,
        'profile': profile.name,
        'card_wallet': cardWalletName,
        'investment_wallet': investmentWalletName,
      };

  factory CsvImportMapping.fromJson(Map<String, dynamic> json) {
    return CsvImportMapping(
      titleColumn: json['title'] as String?,
      valueColumn: json['value'] as String?,
      datetimeColumn: json['datetime'] as String?,
      categoryColumn: json['category_name'] as String?,
      descriptionColumn: json['description'] as String?,
      tagsColumn: json['tags'] as String?,
      walletColumn: json['wallet'] as String?,
      externalIdColumn: json['external_id'] as String?,
      profile: CsvStatementProfile.values.firstWhere(
        (p) => p.name == json['profile'],
        orElse: () => CsvStatementProfile.generic,
      ),
      cardWalletName:
          json['card_wallet'] as String? ?? defaultCardWalletName,
      investmentWalletName:
          json['investment_wallet'] as String? ?? defaultInvestmentWalletName,
    );
  }

  @override
  String toString() =>
      'CsvImportMapping(${asFieldMap}, profile: ${profile.name})';
}
