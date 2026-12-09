import 'package:piggybank/models/csv_import_profile.dart';

/// What a single CSV line actually is, financially.
///
/// Statements mix several kinds of movement in the same amount column: a
/// purchase, a salary, money parked in an investment and the payment of the
/// credit card bill all appear as plain numbers. [CsvMovementKind] is the
/// meaning of the line, so the importer can turn an investment into a wallet
/// transfer instead of an expense (which would inflate the month's spending).
enum CsvMovementKind {
  /// Money spent: purchase, bill, outgoing Pix.
  expense,

  /// Money received: salary, incoming Pix.
  income,

  /// A refund or chargeback. Counted as income, but named apart.
  refund,

  /// Money moved into an investment/caixinha. Not an expense: it becomes a
  /// transfer from the account to the investment wallet.
  investment,

  /// Money moved back out of an investment. Not income.
  redemption,

  /// Payment of the credit card bill. Not an expense: it settles the card
  /// wallet, whose expenses were already imported from the invoice.
  cardPayment,

  /// "Money added to the account by credit card" (Pix on credit). It always
  /// has a matching outgoing Pix with the same transaction id, so importing
  /// both would count the same money twice.
  creditTopUp,

  /// Line deliberately dropped by the profile (e.g. the payment line of an
  /// invoice, whose settlement is imported from the statement).
  ignored;

  /// Transfers move money between the user's own wallets and must not show up
  /// as income or expenses in the statistics.
  bool get isTransfer =>
      this == investment || this == redemption || this == cardPayment;
}

/// Classifies a CSV line from its description text and amount sign.
///
/// The rules mirror how Brazilian bank/card exports write each movement, and
/// only apply to the statement/invoice profiles. A [CsvStatementProfile.generic]
/// file keeps the historical behaviour (sign only), so existing imports do not
/// change meaning.
class CsvStatementClassifier {
  CsvStatementClassifier._();

  /// Lowercases and strips accents so `Aplicação RDB` matches `aplicacao rdb`.
  static String normalize(String value) {
    const replacements = {
      'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
      'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
      'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
      'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
      'ç': 'c', 'ñ': 'n', 'ý': 'y',
    };
    final buffer = StringBuffer();
    for (final rune in value.toLowerCase().runes) {
      final char = String.fromCharCode(rune);
      buffer.write(replacements[char] ?? char);
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Returns the meaning of the line.
  ///
  /// [text] is the concatenation of the title and description columns;
  /// [amount] is the signed value as written in the file.
  static CsvMovementKind classify({
    required String text,
    required double amount,
    required CsvStatementProfile profile,
  }) {
    final normalized = normalize(text);

    switch (profile) {
      case CsvStatementProfile.cardInvoice:
        return _classifyInvoice(normalized, amount);
      case CsvStatementProfile.bankStatement:
        return _classifyStatement(normalized, amount);
      case CsvStatementProfile.generic:
        // Spreadsheets already carry the right sign; keep the legacy rule so
        // nothing changes for files that used to import fine.
        return amount < 0 ? CsvMovementKind.expense : CsvMovementKind.income;
    }
  }

  static CsvMovementKind _classifyInvoice(String text, double amount) {
    // The invoice carries its own settlement line; the account statement
    // imports it as a card payment, so it is dropped here to avoid counting
    // the bill twice.
    if (amount < 0) return CsvMovementKind.ignored;
    if (text.contains('pagamento recebido')) return CsvMovementKind.ignored;
    if (_isRefund(text)) return CsvMovementKind.refund;
    // Every remaining line is a charge on the card.
    return CsvMovementKind.expense;
  }

  static CsvMovementKind _classifyStatement(String text, double amount) {
    if (_isCardPayment(text)) return CsvMovementKind.cardPayment;
    if (_isInvestment(text)) return CsvMovementKind.investment;
    if (_isRedemption(text)) return CsvMovementKind.redemption;
    if (_isCreditTopUp(text)) return CsvMovementKind.creditTopUp;
    // Refunds are checked before the generic "recebido pelo Pix" wording so a
    // "Reembolso recebido pelo Pix" is not taken as plain income.
    if (_isRefund(text)) return CsvMovementKind.refund;

    if (amount < 0) return CsvMovementKind.expense;
    if (amount > 0) return CsvMovementKind.income;
    // A zero-amount statement line has no direction; treat it as neutral.
    return CsvMovementKind.expense;
  }

  static bool _isCardPayment(String text) =>
      text.contains('pagamento de fatura') ||
      text.contains('pagamento da fatura') ||
      text.contains('pagamento fatura');

  static bool _isInvestment(String text) {
    if (!text.contains('aplicacao')) return false;
    return text.contains('rdb') ||
        text.contains('caixinha') ||
        text.contains('investimento');
  }

  static bool _isRedemption(String text) =>
      text.contains('resgate') || text.contains('resgatado');

  static bool _isCreditTopUp(String text) =>
      text.contains('valor adicionado na conta por cartao de credito');

  static bool _isRefund(String text) =>
      text.contains('reembolso') || text.contains('estorno');
}
