import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/ui/ui.dart';

void main() {
  testWidgets(
    'standard editing remains available without Android app actions',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.processText, (
        call,
      ) async {
        expect(call.method, 'ProcessText.queryTextActions');
        return {
          'translator': 'translate externally',
          'search': 'search elsewhere',
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.processText,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: const Scaffold(
            body: TextField(contextMenuBuilder: buildAppTextSelectionToolbar),
          ),
        ),
      );
      final editable = await _select(tester);
      expect(
        editable.contextMenuButtonItems.map((item) => item.label),
        contains('translate externally'),
      );
      expect(find.text('cut'), findsOneWidget);
      expect(find.text('copy'), findsOneWidget);
      expect(find.text('format'), findsNothing);
      expect(find.text('link'), findsNothing);
      await tester.tap(find.byTooltip('more'));
      await tester.pumpAndSettle();
      expect(find.text('select all'), findsOneWidget);
      expect(find.text('translate externally'), findsNothing);
      expect(find.text('search elsewhere'), findsNothing);
      await tester.tap(find.text('select all'));
      await tester.pumpAndSettle();
      expect(
        editable.widget.controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 16),
      );
    },
  );

  testWidgets('overflow styles scroll and stay above the keyboard', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 440);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    addTearDown(tester.view.reset);
    int? selectedAction;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: TextField(
            contextMenuBuilder: (context, field) =>
                buildAppTextSelectionToolbar(
                  context,
                  field,
                  actions: [
                    for (var i = 0; i < 6; i++)
                      ContextMenuButtonItem(
                        label: 'style $i',
                        onPressed: () => selectedAction = i,
                      ),
                  ],
                ),
          ),
        ),
      ),
    );
    await _select(tester);
    await tester.tap(find.byTooltip('more'));
    await tester.pumpAndSettle();
    final panel = find.byType(SingleChildScrollView);
    expect(tester.getBottomRight(panel).dy, lessThan(190));
    expect(find.text('style 5').hitTestable(), findsNothing);
    await tester.drag(panel, const Offset(0, -310));
    await tester.pumpAndSettle();
    await tester.tap(find.text('style 5').hitTestable());
    expect(selectedAction, 5);
    await tester.tap(find.byTooltip('back'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('more'), findsOneWidget);
    expect(panel, findsNothing);
  });
}

Future<EditableTextState> _select(WidgetTester tester) async {
  const nativeMenu = MethodChannel('native_adaptive_toolbox/menu');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(nativeMenu, (_) async => false);
  addTearDown(() => messenger.setMockMethodCallHandler(nativeMenu, null));
  await tester.enterText(find.byType(TextField), 'one selected two');
  final editable = tester.state<EditableTextState>(find.byType(EditableText));
  editable.userUpdateTextEditingValue(
    editable.widget.controller.value.copyWith(
      selection: const TextSelection(baseOffset: 4, extentOffset: 12),
    ),
    SelectionChangedCause.longPress,
  );
  await tester.pump();
  editable.showToolbar();
  await tester.pumpAndSettle();
  return editable;
}
