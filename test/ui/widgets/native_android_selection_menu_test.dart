import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/ui/ui.dart';
import 'package:yap_chat/ui/widgets/native_android_selection_menu.dart';

const _channel = MethodChannel('native_adaptive_toolbox/menu');
const _styledChannel = MethodChannel('com.yapchat.app/selection_menu');

void main() {
  testWidgets('shows fallback when Android declines the native menu', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    await _open(tester, onAction: () => fail('unexpected action'));
    expect(calls.map((call) => call.method), ['showMenu']);
    expect(find.text('fallback'), findsOneWidget);
  });

  testWidgets('routes a chosen native command once and releases the overlay', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return call.method == 'showMenu' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 460);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    addTearDown(tester.view.reset);

    var actions = 0;
    final field = await _open(tester, onAction: () => actions++);
    expect(find.text('fallback'), findsNothing);
    final payload = calls.single.arguments as Map;
    expect(payload['selectionMode'], isTrue);
    expect(payload['items'], [
      {'id': 'selection-0', 'label': 'copy'},
    ]);
    expect((payload['rect'] as List).last, lessThanOrEqualTo(260));

    await _emit(messenger, 'onAction', 0);
    await _emit(messenger, 'onAction', 0);
    await _emit(messenger, 'onDismiss');
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.byType(NativeAndroidSelectionMenu), findsNothing);

    expect(field.showToolbar(), isTrue);
    await tester.pumpAndSettle();
    field.hideToolbar();
    await tester.pumpAndSettle();
    expect(calls.last.method, 'dismissMenu');
    await _emit(messenger, 'onAction', 0);
    expect(actions, 1);
  });

  testWidgets(
    'passes each command label and its style to the native menu',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_styledChannel, (call) async {
        calls.add(call);
        return call.method == 'showMenu' ? true : null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_styledChannel, null),
      );
      SelectionMenuLabelStyle? selectedStyle;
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
                      for (final style in SelectionMenuLabelStyle.values)
                        StyledSelectionMenuItem(
                          label: style.name,
                          labelStyle: style,
                          onPressed: () => selectedStyle = style,
                        ),
                    ],
                  ),
            ),
          ),
        ),
      );
      final field = await _showToolbar(tester);
      final payload = calls.single.arguments as Map;
      final items = payload['items'] as List;
      final labels = items.map((item) => item['label']).toList();
      expect(items.where((item) => item.containsKey('style')), [
        for (final style in SelectionMenuLabelStyle.values)
          {'label': style.name, 'style': style.name},
      ]);
      expect(labels, isNot(contains('format')));
      final requestId = payload['requestId'] as int;
      final bold = labels.indexOf('bold');
      await _emit(messenger, 'onMenuClosed', {
        'requestId': requestId - 1,
        'index': bold,
      }, _styledChannel);
      expect(selectedStyle, isNull);
      final original = field.widget.controller.selection;
      field.widget.controller.selection = TextSelection.collapsed(
        offset: original.end,
      );
      await _emit(messenger, 'onMenuClosed', {
        'requestId': requestId,
        'index': bold,
      }, _styledChannel);
      await tester.pumpAndSettle();
      expect(selectedStyle, SelectionMenuLabelStyle.bold);
      expect(field.widget.controller.selection, original);
      expect(find.text('bold'), findsNothing);
      expect(find.byType(NativeAndroidSelectionMenu), findsNothing);

      final clipboard = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        if (call.method == 'Clipboard.hasStrings') return {'value': false};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      expect(field.showToolbar(), isTrue);
      await tester.pumpAndSettle();
      final copyPayload =
          calls.where((call) => call.method == 'showMenu').last.arguments
              as Map;
      final copyIndex = (copyPayload['items'] as List).indexWhere(
        (item) => item['label'] == 'copy',
      );
      expect(copyIndex, isNonNegative);
      field.widget.controller.selection = TextSelection.collapsed(
        offset: original.end,
      );
      await _emit(messenger, 'onMenuClosed', {
        'requestId': copyPayload['requestId'],
        'index': copyIndex,
      }, _styledChannel);
      await tester.pumpAndSettle();
      expect(clipboard, ['selected']);
    },
    skip: !const bool.fromEnvironment(
      'YAP_NATIVE_SELECTION_MENU',
      defaultValue: true,
    ),
  );
}

Future<void> _emit(
  TestDefaultBinaryMessenger messenger,
  String name, [
  Object? value,
  MethodChannel channel = _channel,
]) async {
  final response = Completer<void>();
  await messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall(name, value)),
    (_) => response.complete(),
  );
  await response.future;
}

Future<EditableTextState> _open(
  WidgetTester tester, {
  required VoidCallback onAction,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TextField(
          contextMenuBuilder: (_, field) => NativeAndroidSelectionMenu(
            field: field,
            anchors: field.contextMenuAnchors,
            items: [
              ContextMenuButtonItem(
                type: ContextMenuButtonType.copy,
                onPressed: onAction,
              ),
            ],
            fallback: const Text('fallback'),
          ),
        ),
      ),
    ),
  );
  return _showToolbar(tester);
}

Future<EditableTextState> _showToolbar(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField), 'selected text');
  final field = tester.state<EditableTextState>(find.byType(EditableText));
  field.userUpdateTextEditingValue(
    field.widget.controller.value.copyWith(
      selection: const TextSelection(baseOffset: 0, extentOffset: 8),
    ),
    SelectionChangedCause.longPress,
  );
  await tester.pump();
  expect(field.showToolbar(), isTrue);
  await tester.pumpAndSettle();
  return field;
}
