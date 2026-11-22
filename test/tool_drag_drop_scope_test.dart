import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teigi/app.dart';
import 'package:teigi/core/ffmpeg/engine/desktop_ffmpeg_engine.dart';
import 'package:teigi/core/ffmpeg/engine/ffmpeg_engine.dart';
import 'package:teigi/core/models/app_settings.dart';
import 'package:teigi/features/convert/convert_page.dart';
import 'package:teigi/features/queue/queue_panel.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_tag_editor_view.dart';
import 'package:teigi/features/tools/ncm_decrypt_view.dart';
import 'package:teigi/features/tools/tools_page.dart';
import 'package:teigi/providers/ffmpeg_provider.dart';
import 'package:teigi/providers/queue_provider.dart';
import 'package:teigi/providers/settings_provider.dart';
import 'package:teigi/shared/layout/desktop_navigation_rail.dart';

class _FakeFfmpegNotifier extends FfmpegStatusNotifier {
  @override
  Future<FfmpegEngineStatus> build() async {
    return const FfmpegEngineStatus(
      isReady: true,
      version: 'test-0.0',
      resolvedExecutablePath: 'ffmpeg',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late File sampleMp3;
  late File sampleNcm;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('teigi_drop_scope_test_');
    sampleMp3 = File('${tempDir.path}/test_track.mp3')..writeAsBytesSync(
      // Minimal ID3v2 container bytes
      [
        0x49, 0x44, 0x33, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xFF, 0xFB, 0x90, 0x00, 0x00, 0x00, 0x00, 0x00,
      ],
    );
    sampleNcm = File('${tempDir.path}/sample.ncm')..writeAsBytesSync(
      [0x43, 0x54, 0x45, 0x4E, 0x46, 0x44, 0x41, 0x4D],
    );
  });

  tearDownAll(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Widget buildTestableApp({
    required Widget child,
    SharedPreferences? prefs,
    AppSettings? settings,
  }) {
    return ProviderScope(
      overrides: [
        if (prefs != null) sharedPreferencesProvider.overrideWithValue(prefs),
        if (settings != null && prefs != null)
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
        ffmpegStatusProvider.overrideWith(() => _FakeFfmpegNotifier()),
        ffmpegEngineProvider.overrideWithValue(DesktopFfmpegEngine()),
      ],
      child: MaterialApp(
        home: Scaffold(body: child),
      ),
    );
  }

  Future<void> pumpFullApp(
    WidgetTester tester, {
    required Size size,
    String initialLocation = '/convert',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'language': 'zh'});
    final prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(
            (ref) => SettingsNotifier(settings, prefs),
          ),
          ffmpegStatusProvider.overrideWith(() => _FakeFfmpegNotifier()),
          ffmpegEngineProvider.overrideWithValue(DesktopFfmpegEngine()),
        ],
        child: const TeigiApp(),
      ),
    );
    await tester.pump();
    router.go(initialLocation);
    await tester.pumpAndSettle();
  }

  group('T1 Drag-and-Drop Scope & Single Add-Button Isolation', () {
    testWidgets('空状态 NCM 解密器仅包含放置卡片内的单一添加按钮；导入后出现顶部添加按钮且系统拖放目标移除', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({'language': 'zh'});
      final prefs = await SharedPreferences.getInstance();
      final settings = await AppSettings.load(prefs);

      await tester.pumpWidget(
        buildTestableApp(
          prefs: prefs,
          settings: settings,
          child: const NcmDecryptView(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 空状态断言：
      // 放置卡片内有且仅有一个添加按钮
      expect(find.widgetWithText(FilledButton, '添加 NCM 文件'), findsOneWidget);
      // 顶部 Header 中无重复的 '添加文件' 按钮
      expect(find.widgetWithText(FilledButton, '添加文件'), findsNothing);
      // 整个页面仅有一个 DropTarget，且位于卡片居中位置
      final ncmDropFinder = find.byType(DropTarget);
      expect(ncmDropFinder, findsOneWidget);

      final dropRect = tester.getRect(ncmDropFinder);
      expect(dropRect.width, lessThanOrEqualTo(480.0 + 32.0)); // 约束在卡片宽度范围

      // 2. 模拟拖入 NCM 文件
      final dropTarget = tester.widget<DropTarget>(ncmDropFinder);
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(sampleNcm.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pumpAndSettle();

      // 3. 填充状态断言：
      // 空状态放置卡片消失
      expect(find.text('添加 NCM 文件'), findsNothing);
      // 顶部 Header 出现添加按钮
      expect(find.widgetWithText(FilledButton, '添加文件'), findsOneWidget);
      // 填充后无显式添加卡片，故不再挂载全局或局部系统 DropTarget
      expect(find.byType(DropTarget), findsNothing);
    });

    testWidgets('空状态音频标签编辑器仅包含放置卡片内单一添加按钮；导入后出现顶部添加按钮且系统拖放目标移除', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({'language': 'zh'});
      final prefs = await SharedPreferences.getInstance();
      final settings = await AppSettings.load(prefs);

      await tester.pumpWidget(
        buildTestableApp(
          prefs: prefs,
          settings: settings,
          child: const AudioTagEditorView(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 空状态断言：
      // 放置卡片内包含且仅包含一个添加按钮
      expect(find.widgetWithText(FilledButton, '添加音频文件'), findsOneWidget);
      // 顶部 Header 中无重复添加按钮
      expect(find.byType(FilledButton), findsOneWidget);
      // 整个页面仅有一个 DropTarget
      final tagDropFinder = find.byType(DropTarget);
      expect(tagDropFinder, findsOneWidget);

      // 2. 模拟拖入音频文件
      final dropTarget = tester.widget<DropTarget>(tagDropFinder);
      await tester.runAsync(() async {
        dropTarget.onDragDone?.call(
          DropDoneDetails(
            files: [DropItemFile(sampleMp3.path)],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      // 3. 填充状态断言：
      // 顶部 Header 浮现添加音频文件按钮
      expect(find.widgetWithText(FilledButton, '添加音频文件'), findsOneWidget);
      // 空状态放置卡片已替换为工作区，DropTarget 从组件树卸载
      expect(find.byType(DropTarget), findsNothing);
    });

    testWidgets('在音频标签编辑器放置卡片拖入音频：不触发 Convert 队列入队，不触发路由跳转或返回', (tester) async {
      await pumpFullApp(tester, size: const Size(1280, 800), initialLocation: '/tools');

      // 从 /tools 打开音频标签编辑器
      await tester.tap(find.text('音频标签'));
      await tester.pumpAndSettle();

      expect(find.byType(AudioTagEditorView), findsOneWidget);

      // 验证此时全局树中唯一的 DropTarget 属于 AudioTagEditorView 内部的空卡片
      final tagDropFinder = find.descendant(
        of: find.byType(AudioTagEditorView),
        matching: find.byType(DropTarget),
      );
      expect(tagDropFinder, findsOneWidget);

      // 执行拖放
      final dropTarget = tester.widget<DropTarget>(tagDropFinder);
      await tester.runAsync(() async {
        dropTarget.onDragDone?.call(
          DropDoneDetails(
            files: [DropItemFile(sampleMp3.path)],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      // 验证未返回 Convert，仍停留在 AudioTagEditorView
      expect(find.byType(AudioTagEditorView), findsOneWidget);

      // 获取 ProviderContainer 验证 Convert queue 队列严格为 0
      final element = tester.element(find.byType(AudioTagEditorView));
      final container = ProviderScope.containerOf(element);
      final convertQueue = container.read(queueProvider);
      expect(convertQueue.isEmpty, isTrue);
    });

    testWidgets('Convert 页面仅左侧工作台卡片具备 DropTarget，右侧队列面板与导航栏均无拖放接收能力', (tester) async {
      await pumpFullApp(tester, size: const Size(1280, 800), initialLocation: '/convert');

      expect(find.byType(ConvertPage), findsOneWidget);

      // 仅工作台卡片具有 DropTarget
      final convertDropFinder = find.byType(DropTarget);
      expect(convertDropFinder, findsOneWidget);

      // 验证右侧 QueuePanel 无 DropTarget
      expect(
        find.descendant(
          of: find.byType(QueuePanel),
          matching: find.byType(DropTarget),
        ),
        findsNothing,
      );

      // 验证外层 DesktopNavigationRail 无 DropTarget
      expect(
        find.descendant(
          of: find.byType(DesktopNavigationRail),
          matching: find.byType(DropTarget),
        ),
        findsNothing,
      );

      // 拖放测试：在 Convert 工作台卡片放置文件，正常进入 Convert queue
      final dropTarget = tester.widget<DropTarget>(convertDropFinder);
      dropTarget.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(sampleMp3.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pumpAndSettle();

      final element = tester.element(find.byType(ConvertPage));
      final container = ProviderScope.containerOf(element);
      final convertQueue = container.read(queueProvider);
      expect(convertQueue.length, 1);
    });

    testWidgets('工具选择页 (ToolsPage) 无任何 DropTarget 挂载，防止非预期全局拖拽事件响应', (tester) async {
      await pumpFullApp(tester, size: const Size(1280, 800), initialLocation: '/tools');

      expect(find.byType(ToolsPage), findsOneWidget);
      // ToolsPage 仅呈现工具卡片网格，不提供直接接收拖拽文件的卡片，因而必须无 DropTarget
      expect(find.byType(DropTarget), findsNothing);
    });

    testWidgets('响应式紧凑屏幕 (Compact) 下空状态与填充状态顶部添加按钮形态正常适配', (tester) async {
      // 1. 紧凑模式 NCM 解密器
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({'language': 'zh'});
      final prefs = await SharedPreferences.getInstance();
      final settings = await AppSettings.load(prefs);

      await tester.pumpWidget(
        buildTestableApp(
          prefs: prefs,
          settings: settings,
          child: const NcmDecryptView(),
        ),
      );
      await tester.pumpAndSettle();

      // 空状态：仅中央卡片有按钮，顶部 Header 紧凑模式不展示 IconButton.filled
      expect(find.widgetWithText(FilledButton, '添加 NCM 文件'), findsOneWidget);
      expect(find.byType(IconButton), findsOneWidget); // 仅返回箭头按钮

      // 导入文件
      final ncmDrop = tester.widget<DropTarget>(find.byType(DropTarget));
      ncmDrop.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(sampleNcm.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pumpAndSettle();

      // 填充后：顶部 Header 出现紧凑模式的 IconButton.filled
      expect(find.widgetWithText(FilledButton, '添加 NCM 文件'), findsNothing);
      expect(find.byTooltip('添加文件'), findsOneWidget);
    });
  });
}
