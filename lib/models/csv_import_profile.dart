/// How a CSV file means its amount column.
///
/// Bank statements and credit card invoices both arrive as CSV, but the sign
/// of the amount means opposite things: on a statement `-50` is money leaving
/// the account, on an invoice `50` is a purchase and `-50` is the payment that
/// settles it. The profile tells the importer which one it is looking at.
enum CsvStatementProfile {
  /// Generic spreadsheet: the sign already means income (positive) or
  /// expense (negative). Also used for Oinkoin's own CSV export.
  generic,

  /// Bank/account statement: positive is money in, negative is money out.
  bankStatement,

  /// Credit card invoice: every positive line is a purchase (expense) and a
  /// negative line is the payment that settled the invoice.
  cardInvoice;

  /// Detects the profile from the CSV headers.
  ///
  /// Detection is deliberately conservative: an unknown layout stays
  /// [generic] so a spreadsheet is never reinterpreted with inverted signs.
  static CsvStatementProfile detect(List<String> headers) {
    final lower = headers
        .map((h) => h.trim().toLowerCase())
        .where((h) => h.isNotEmpty)
        .toList();
    bool has(String name) => lower.contains(name);

    // Nubank-style account statement: Data,Valor,Identificador,Descrição
    final hasStatementColumns = lower.any((h) => h.contains('valor')) &&
        lower.any((h) => h.startsWith('descri'));
    if (lower.contains('identificador') || hasStatementColumns) {
      return CsvStatementProfile.bankStatement;
    }

    // Nubank-style invoice: exactly date,title,amount.
    if (lower.length == 3 && has('date') && has('title') && has('amount')) {
      return CsvStatementProfile.cardInvoice;
    }

    return CsvStatementProfile.generic;
  }

  /// Whether categories are derived from the transaction text instead of a
  /// CSV column. When true, a category column is not required.
  bool get derivesCategories => this != CsvStatementProfile.generic;
}
