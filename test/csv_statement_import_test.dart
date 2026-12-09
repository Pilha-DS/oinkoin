import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/csv_import_mapping.dart';
import 'package:piggybank/models/csv_import_profile.dart';
import 'package:piggybank/services/csv_import_service.dart';
import 'package:piggybank/services/csv_statement_classifier.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'helpers/test_database.dart';

/// Tests for importing Brazilian bank statements and credit card invoices.
///
/// The fixtures mirror the real Nubank layouts: a statement with
/// `Data,Valor,Identificador,Descrição` (signed amounts) and an invoice with
/// `date,title,amount` (all charges positive, payment negative).
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    I18n.define(const Locale('en', 'US'));
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'Europe/Vienna';
  });

  // ---------------------------------------------------------------------------
  // Profile detection
  // ---------------------------------------------------------------------------

  group('CsvStatementProfile.detect', () {
    test('recognises a bank statement', () {
      expect(
        CsvStatementProfile.detect(
            ['Data', 'Valor', 'Identificador', 'Descrição']),
        CsvStatementProfile.bankStatement,
      );
    });

    test('recognises a credit card invoice', () {
      expect(
        CsvStatementProfile.detect(['date', 'title', 'amount']),
        CsvStatementProfile.cardInvoice,
      );
    });

    test('keeps a generic spreadsheet generic', () {
      expect(
        CsvStatementProfile.detect(
            ['Title', 'Value', 'Datetime', 'Category', 'Wallet']),
        CsvStatementProfile.generic,
      );
    });

    test('generic files still require a category column', () {
      final generic = CsvImportMapping(
        valueColumn: 'Amount',
        datetimeColumn: 'Date',
      );
      expect(generic.hasMinimumMapping, isFalse);

      final statement = CsvImportMapping(
        valueColumn: 'Valor',
        datetimeColumn: 'Data',
        profile: CsvStatementProfile.bankStatement,
      );
      expect(statement.hasMinimumMapping, isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // Classification rules
  // ---------------------------------------------------------------------------

  group('CsvStatementClassifier', () {
    CsvMovementKind classify(
      String text,
      double amount, {
      CsvStatementProfile profile = CsvStatementProfile.bankStatement,
    }) =>
        CsvStatementClassifier.classify(
          text: text,
          amount: amount,
          profile: profile,
        );

    test('investments and redemptions are transfers, not expenses', () {
      expect(classify('Aplicação RDB', -14.03),
          CsvMovementKind.investment);
      expect(classify('Resgate RDB', 1.58), CsvMovementKind.redemption);
    });

    test('card bill payment is a transfer', () {
      expect(classify('Pagamento de fatura', -5310.38),
          CsvMovementKind.cardPayment);
    });

    test('credit card top-up is recognised', () {
      expect(
        classify(
            'Valor adicionado na conta por cartão de crédito - Valor adicionado para Pix no Crédito',
            50),
        CsvMovementKind.creditTopUp,
      );
    });

    test('refunds win over the plain incoming Pix wording', () {
      expect(
        classify('Reembolso recebido pelo Pix - PIX Marketplace', 42.79),
        CsvMovementKind.refund,
      );
    });

    test('sign decides plain purchases and incoming Pix', () {
      expect(classify('Compra no débito - MERCADO PANE', -99.37),
          CsvMovementKind.expense);
      expect(classify('Transferência recebida pelo Pix - JENIFFER', 1550),
          CsvMovementKind.income);
      expect(classify('Transferência enviada pelo Pix - UBER', -50),
          CsvMovementKind.expense);
    });

    test('invoice charges are expenses even when the amount is positive', () {
      expect(
        classify('Deepseek', 31.26,
            profile: CsvStatementProfile.cardInvoice),
        CsvMovementKind.expense,
      );
    });

    test('invoice payment line is dropped', () {
      expect(
        classify('Pagamento recebido', -5310.38,
            profile: CsvStatementProfile.cardInvoice),
        CsvMovementKind.ignored,
      );
    });

    test('generic profile keeps the legacy sign rule', () {
      expect(
        classify('Qualquer coisa', 10,
            profile: CsvStatementProfile.generic),
        CsvMovementKind.income,
      );
      expect(
        classify('Qualquer coisa', -10,
            profile: CsvStatementProfile.generic),
        CsvMovementKind.expense,
      );
    });
  });

  // ---------------------------------------------------------------------------
  // Planning
  // ---------------------------------------------------------------------------

  const statementCsv = 'Data,Valor,Identificador,Descrição\n'
      '01/12/2026,2600.00,id-1,Transferência recebida pelo Pix - OMNY TECNOLOGIA LTDA\n'
      '01/12/2026,-100.00,id-2,Compra no débito - MERCADO PANE\n'
      '01/12/2026,50.00,id-3,Valor adicionado na conta por cartão de crédito - Valor adicionado para Pix no Crédito\n'
      '01/12/2026,-50.00,id-3,Transferência enviada pelo Pix - JONATHAN\n'
      '01/12/2026,-5310.38,id-4,Pagamento de fatura\n'
      '03/12/2026,1.58,id-5,Resgate RDB\n'
      '03/12/2026,-14.03,id-6,Aplicação RDB\n'
      '03/12/2026,42.79,id-7,Reembolso recebido pelo Pix - PIX Marketplace';

  const invoiceCsv = 'date,title,amount\n'
      '2026-12-08,IOF de compra internacional,"1,09"\n'
      '2026-12-08,Deepseek,"31,26"\n'
      '2026-12-08,Estorno de compra,"10,00"\n'
      '2026-12-01,Pagamento recebido,"- 5.310,38"';

  test('statement plan turns investments into transfers and merges the '
      'credit top-up pair', () {
    final parsed = CsvImportService.parseCsv(statementCsv);
    final mapping = CsvImportService.autoMap(parsed.headers);

    expect(mapping.profile, CsvStatementProfile.bankStatement);
    expect(mapping.externalIdColumn, 'Identificador');

    final plan = CsvImportService.planMovements(parsed.rows, mapping);
    final counts = <CsvMovementKind, int>{};
    for (final movement in plan) {
      counts[movement.kind] = (counts[movement.kind] ?? 0) + 1;
    }

    expect(counts[CsvMovementKind.income], 1);
    expect(counts[CsvMovementKind.expense], 2); // debit purchase + outgoing Pix
    expect(counts[CsvMovementKind.investment], 1);
    expect(counts[CsvMovementKind.redemption], 1);
    expect(counts[CsvMovementKind.cardPayment], 1);
    expect(counts[CsvMovementKind.refund], 1);
    expect(counts[CsvMovementKind.ignored], 1); // merged credit top-up line

    final investment =
        plan.firstWhere((m) => m.kind == CsvMovementKind.investment);
    expect(investment.isTransfer, isTrue);
    expect(investment.destinationWalletName,
        CsvImportMapping.defaultInvestmentWalletName);
    expect(investment.categoryName, isNull);

    final redemption =
        plan.firstWhere((m) => m.kind == CsvMovementKind.redemption);
    expect(redemption.sourceWalletName,
        CsvImportMapping.defaultInvestmentWalletName);
  });

  test('invoice plan flags every charge as expense and drops the payment', () {
    final parsed = CsvImportService.parseCsv(invoiceCsv);
    final mapping = CsvImportService.autoMap(parsed.headers);

    expect(mapping.profile, CsvStatementProfile.cardInvoice);

    final plan = CsvImportService.planMovements(parsed.rows, mapping);
    final usable =
        plan.where((m) => m.kind != CsvMovementKind.ignored).toList();

    expect(usable.length, 3);
    final expenses =
        usable.where((m) => m.kind == CsvMovementKind.expense).toList();
    expect(expenses.length, 2);
    expect(expenses.every((m) => m.signedAmount < 0), isTrue);
    expect(expenses.first.sourceWalletName,
        CsvImportMapping.defaultCardWalletName);

    // A chargeback is money back on the card, so it also belongs to the card.
    final refund =
        usable.firstWhere((m) => m.kind == CsvMovementKind.refund);
    expect(refund.signedAmount, 10.0);
    expect(refund.sourceWalletName, CsvImportMapping.defaultCardWalletName);
  });

  test('preview reports the kind breakdown', () {
    final parsed = CsvImportService.parseCsv(statementCsv);
    final mapping = CsvImportService.autoMap(parsed.headers);
    final preview = CsvImportService.buildPreview(parsed.rows, mapping);

    expect(preview.totalParsableRows, 7);
    expect(preview.kindCounts[CsvMovementKind.ignored], 1);
    expect(preview.kindCounts[CsvMovementKind.investment], 1);
    expect(preview.uniqueWallets,
        containsAll(['cartoes', 'Caixinha RDB']));
  });

  // ---------------------------------------------------------------------------
  // Import into the database
  // ---------------------------------------------------------------------------

  group('import', () {
    setUp(() async {
      await TestDatabaseHelper.setupTestDatabase();
    });

    test('statement import creates transfers and no investment expense',
        () async {
      final parsed = CsvImportService.parseCsv(statementCsv);
      final mapping = CsvImportService.autoMap(parsed.headers);

      final result = await CsvImportService.importRecords(
        parsed.rows,
        mapping,
        database: ServiceConfig.database,
      );

      // 8 rows, one merged credit line → 7 records, no parse errors.
      expect(result.imported, 7);
      expect(result.skippedErrors, 0);

      final records = await ServiceConfig.database.getAllRecords();
      expect(records.length, 7);

      final wallets = await ServiceConfig.database.getAllWallets();
      final walletNames = wallets.map((w) => w.name).toSet();
      expect(walletNames, contains(CsvImportMapping.defaultInvestmentWalletName));
      expect(walletNames, contains(CsvImportMapping.defaultCardWalletName));

      final investmentWallet = wallets.firstWhere(
          (w) => w.name == CsvImportMapping.defaultInvestmentWalletName);
      final cardWallet = wallets
          .firstWhere((w) => w.name == CsvImportMapping.defaultCardWalletName);

      // Investment and redemption are transfers into/out of the caixinha.
      final investmentTransfer = records.where((r) =>
          r!.transferWalletId == investmentWallet.id && r.value! < 0);
      expect(investmentTransfer.length, 1);
      expect(investmentTransfer.first!.value, -14.03);

      final redemptionTransfer = records.where((r) =>
          r!.walletId == investmentWallet.id &&
          r.transferWalletId != null &&
          r.value! < 0);
      expect(redemptionTransfer.length, 1);
      expect(redemptionTransfer.first!.value, -1.58);

      // Card bill payment settles the card wallet.
      final cardPayment =
          records.where((r) => r!.transferWalletId == cardWallet.id);
      expect(cardPayment.length, 1);
      expect(cardPayment.first!.value, -5310.38);

      // Transfers never carry a category, so they stay out of the totals.
      expect(investmentTransfer.first!.category, isNull);
      expect(cardPayment.first!.category, isNull);

      // The debit purchase and the outgoing Pix are ordinary expenses.
      final expenses = records.where(
          (r) => r!.category?.categoryType == CategoryType.expense);
      expect(expenses.length, 2);
      expect(expenses.every((r) => r!.value! < 0), isTrue);
    });

    test('invoice import charges the card wallet and skips the payment',
        () async {
      final parsed = CsvImportService.parseCsv(invoiceCsv);
      final mapping = CsvImportService.autoMap(parsed.headers);

      final result = await CsvImportService.importRecords(
        parsed.rows,
        mapping,
        database: ServiceConfig.database,
      );

      expect(result.imported, 3);
      expect(result.skippedErrors, 0);

      final records = await ServiceConfig.database.getAllRecords();
      expect(records.length, 3);

      final wallets = await ServiceConfig.database.getAllWallets();
      final cardWallet = wallets
          .firstWhere((w) => w.name == CsvImportMapping.defaultCardWalletName);
      expect(records.every((r) => r!.walletId == cardWallet.id), isTrue);

      // Charges are negative, the chargeback is positive; nothing landed in
      // the account wallet.
      final expenses = records.where((r) => r!.value! < 0).toList();
      expect(expenses.length, 2);
      expect(expenses.every((r) => r!.category?.categoryType ==
          CategoryType.expense), isTrue);

      final values = records.map((r) => r!.value).toSet();
      expect(values, contains(-31.26));
      expect(values, contains(-1.09));
      expect(values, contains(10.0));
    });

    test('a generic spreadsheet keeps its previous behaviour', () async {
      const csv = 'title,amount,date,category\n'
          'Groceries,-45.50,2024-01-15,Food';

      final parsed = CsvImportService.parseCsv(csv);
      final mapping = CsvImportService.autoMap(parsed.headers);

      expect(mapping.profile, CsvStatementProfile.generic);

      await CsvImportService.importRecords(
        parsed.rows,
        mapping,
        database: ServiceConfig.database,
      );

      final records = await ServiceConfig.database.getAllRecords();
      expect(records.length, 1);
      expect(records.first!.value, -45.5);
      expect(records.first!.category?.name, 'Food');
      expect(records.first!.transferWalletId, isNull);
    });
  });
}
