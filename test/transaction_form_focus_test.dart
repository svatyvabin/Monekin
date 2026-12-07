import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monekin/app/transactions/form/state/transaction_form_controller.dart';
import 'package:monekin/app/transactions/form/widgets/transaction_form_amount_block.dart';
import 'package:monekin/app/transactions/form/widgets/transaction_form_fields.dart';
import 'package:monekin/core/models/transaction/transaction_type.enum.dart';
import 'package:monekin/core/presentation/app_colors.dart';
import 'package:monekin/i18n/generated/translations.g.dart';
import 'package:provider/provider.dart';

void main() {
  Future<TransactionFormController> pumpAmountAndTitle(
    WidgetTester tester, {
    required List<MethodCall> textInputCalls,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      (call) async {
        textInputCalls.add(call);
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        null,
      );
    });

    final controller = TransactionFormController()
      ..transactionType = TransactionType.expense;
    addTearDown(controller.dispose);

    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider.value(
          value: controller,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            theme: ThemeData(
              colorScheme: scheme,
              extensions: [AppColors.fromColorScheme(scheme)],
            ),
            home: Scaffold(
              body: Column(
                children: [
                  const TransactionFormAmountBlock(),
                  TransactionTitleField(
                    controller: controller.titleController,
                    focusNode: controller.titleFocusNode,
                    textInputAction: TextInputAction.next,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return controller;
  }

  testWidgets(
    'Android: Next from amount waits for keyboard hide and resets clearClient before focusing title',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      addTearDown(tester.view.resetViewInsets);

      final calls = <MethodCall>[];
      final controller = await pumpAmountAndTitle(
        tester,
        textInputCalls: calls,
      );

      // Focus amount and simulate soft keyboard visible.
      controller.amountFocusNode.requestFocus();
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 700);
      await tester.pump();
      calls.clear();

      // Trigger Next on amount field.
      controller.moveFocusFromAmountToTitle();
      await tester.pump();

      // While the numeric keyboard is still visible, title must not steal
      // focus or open a text input connection yet.
      expect(controller.amountFocusNode.hasFocus, isFalse);
      expect(controller.titleFocusNode.hasFocus, isFalse);
      expect(
        calls.map((c) => c.method),
        containsAllInOrder(['TextInput.clearClient', 'TextInput.hide']),
      );
      expect(calls.where((c) => c.method == 'TextInput.setClient'), isEmpty);
      calls.clear();

      // Simulate Android finishing the keyboard hide animation.
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      await tester.pump();

      expect(controller.titleFocusNode.hasFocus, isTrue);
      final methods = calls.map((c) => c.method).toList();
      final clearIdx = methods.indexOf('TextInput.clearClient');
      final setClientIdx = methods.indexOf('TextInput.setClient');
      expect(clearIdx, greaterThanOrEqualTo(0));
      expect(setClientIdx, greaterThan(clearIdx));

      final setClientArgs = calls[setClientIdx].arguments as List<dynamic>;
      final config = setClientArgs[1] as Map<dynamic, dynamic>;
      final inputType = config['inputType'] as Map<dynamic, dynamic>;
      expect(inputType['name'], 'TextInputType.text');
    },
  );

  testWidgets(
    'Android: direct tap on title while amount is focused cleanly resets IME before focusing title',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      addTearDown(tester.view.resetViewInsets);

      final calls = <MethodCall>[];
      final controller = await pumpAmountAndTitle(
        tester,
        textInputCalls: calls,
      );

      controller.amountFocusNode.requestFocus();
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 700);
      await tester.pump();
      calls.clear();

      // Tap directly on the title field while the numeric keyboard is open.
      await tester.tap(find.byType(TransactionTitleField));
      await tester.pump();

      expect(controller.amountFocusNode.hasFocus, isFalse);
      expect(controller.titleFocusNode.hasFocus, isFalse);
      expect(
        calls.map((c) => c.method),
        containsAllInOrder(['TextInput.clearClient', 'TextInput.hide']),
      );
      expect(calls.where((c) => c.method == 'TextInput.setClient'), isEmpty);
      calls.clear();

      // Keyboard finishes hiding -> bridge sends clearClient then focuses title.
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      await tester.pump();

      expect(controller.titleFocusNode.hasFocus, isTrue);
      final methods = calls.map((c) => c.method).toList();
      final clearIdx = methods.indexOf('TextInput.clearClient');
      final setClientIdx = methods.indexOf('TextInput.setClient');
      expect(clearIdx, greaterThanOrEqualTo(0));
      expect(setClientIdx, greaterThan(clearIdx));

      // Verify Chinese Pinyin composing state is preserved in title field.
      final titleEditable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byType(TransactionTitleField),
          matching: find.byType(EditableText),
        ),
      );
      titleEditable.updateEditingValue(
        const TextEditingValue(
          text: 'wucan',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        ),
      );
      await tester.pump();
      expect(
        controller.titleController.value.composing,
        const TextRange(start: 0, end: 5),
      );
    },
  );

  testWidgets(
    'Android: fallback timer focuses title even if viewInsets stays non-zero',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      addTearDown(tester.view.resetViewInsets);

      final calls = <MethodCall>[];
      final controller = await pumpAmountAndTitle(
        tester,
        textInputCalls: calls,
      );

      controller.amountFocusNode.requestFocus();
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 700);
      await tester.pump();
      calls.clear();

      controller.moveFocusFromAmountToTitle();
      await tester.pump();
      expect(controller.titleFocusNode.hasFocus, isFalse);

      // Advance past the 450ms fallback timeout.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      expect(controller.titleFocusNode.hasFocus, isTrue);
    },
  );

  testWidgets(
    'Android: focusing amount again cancels pending transition to title',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      addTearDown(tester.view.resetViewInsets);

      final calls = <MethodCall>[];
      final controller = await pumpAmountAndTitle(
        tester,
        textInputCalls: calls,
      );

      controller.amountFocusNode.requestFocus();
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 700);
      await tester.pump();

      controller.moveFocusFromAmountToTitle();
      await tester.pump();
      expect(controller.titleFocusNode.hasFocus, isFalse);

      // User taps back into amount before keyboard finishes hiding.
      controller.amountFocusNode.requestFocus();
      await tester.pump();
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump(const Duration(milliseconds: 400));

      expect(controller.amountFocusNode.hasFocus, isTrue);
      expect(controller.titleFocusNode.hasFocus, isFalse);
    },
  );

  testWidgets(
    'Non-Android: Next from amount focuses title immediately without waiting',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final calls = <MethodCall>[];
      final controller = await pumpAmountAndTitle(
        tester,
        textInputCalls: calls,
      );

      controller.amountFocusNode.requestFocus();
      await tester.pump();

      controller.moveFocusFromAmountToTitle();
      await tester.pump();

      expect(controller.titleFocusNode.hasFocus, isTrue);
    },
  );
}
