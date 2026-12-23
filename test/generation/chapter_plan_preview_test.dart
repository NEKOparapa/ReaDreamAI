import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rea_dream_ai/base/config_service.dart';
import 'package:rea_dream_ai/base/log/log_service.dart';
import 'package:rea_dream_ai/services/llm_service/llm_service.dart';
import 'package:rea_dream_ai/ui/creation/ai_novel_creation/novel_generation_progress_page.dart';

// 避免组件测试结束后仍有未完成的异步日志写入占用临时目录。
class _TestLogFile extends Fake implements File {
  @override
  String get path => 'app.log';

  @override
  Future<bool> exists() async => true;

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async => this;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late Future<String> Function() reply;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('chapter_plan_preview_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temp.path,
    );
    await ConfigService().init();
    await IOOverrides.runZoned(
      LogService.instance.init,
      createFile: (_) => _TestLogFile(),
    );
    await ConfigService().modifySettings({
      'languageApis': [
        {'id': 'test', 'name': 'test', 'url': 'https://test.invalid'},
      ],
      'activeLanguageApiId': 'test',
    });
    http.runWithClient(
      () => LlmService.instance,
      () => MockClient((request) async {
        final content = await reply();
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': content},
                },
              ],
            }),
          ),
          200,
        );
      }),
    );
  });

  tearDownAll(() => temp.delete(recursive: true));

  Widget progressPage({bool linear = false}) => MaterialApp(
    home: NovelGenerationProgressPage(
      isLinearMode: linear,
      outline: {
        'title': linear ? '线性测试' : '并行测试',
        'background_setting': '',
        'writing_style': '',
        'main_characters': [],
        'storyline': [
          {'chapter_title': '来信', 'chapter_summary': '发现一封信'},
          if (linear) {'chapter_title': '启程', 'chapter_summary': '离开小镇'},
        ],
      },
    ),
  );

  testWidgets('并行生成时规划成功即显示，点开按段查看，重新规划失败不显示旧内容', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final plan = Completer<String>();
    final writing = Completer<String>();
    reply = () => plan.isCompleted ? writing.future : plan.future;
    await tester.pumpWidget(progressPage());
    await tester.pump();
    expect(find.textContaining('章节规划'), findsNothing);

    plan.complete('{"2":"拆开信封。","1":"检查邮戳。"}');
    await tester.pump();
    await tester.pump();
    expect(find.text('章节规划 · 共 2 段'), findsOneWidget);
    expect(find.text('检查邮戳。'), findsOneWidget);
    expect(find.text('拆开信封。'), findsNothing);
    await tester.tap(find.text('检查邮戳。'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 段'), findsOneWidget);
    expect(find.text('第 2 段'), findsOneWidget);
    expect(find.text('拆开信封。'), findsOneWidget);

    writing.complete('<textarea>正文</textarea>');
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('完成并保存'), findsOneWidget);
    expect(find.text('检查邮戳。'), findsOneWidget);

    reply = () async => '{}';
    await tester.tap(find.byTooltip('重新生成本章'));
    await tester.pump();
    expect(find.text('检查邮戳。'), findsNothing);
    // 推进两次规划重试的等待时间。
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('失败'), findsOneWidget);
    expect(find.textContaining('章节规划 ·'), findsNothing);
  });

  testWidgets('线性规划时可先查看已成功的章节，后续章节独立显示', (tester) async {
    final second = Completer<String>();
    var calls = 0;
    reply = () async => switch (++calls) {
      1 => '{"1":"收到一封信。"}',
      2 => await second.future,
      _ => '<textarea>正文</textarea>',
    };
    await tester.pumpWidget(progressPage(linear: true));
    await tester.pump();
    expect(find.text('规划完成，等待写作'), findsOneWidget);
    expect(find.text('收到一封信。'), findsOneWidget);
    expect(find.text('章节规划 · 共 1 段'), findsOneWidget);
    second.complete('{"1":"坐上火车。"}');
    await tester.pumpAndSettle();
    expect(find.text('收到一封信。'), findsOneWidget);
    expect(find.text('坐上火车。'), findsOneWidget);
    expect(find.text('完成并保存'), findsOneWidget);
    expect(calls, 4);
  });
}
