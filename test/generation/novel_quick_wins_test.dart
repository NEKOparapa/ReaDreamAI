import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rea_dream_ai/base/config_service.dart';
import 'package:rea_dream_ai/base/log/log_service.dart';
import 'package:rea_dream_ai/models/book.dart';
import 'package:rea_dream_ai/models/character_card_model.dart';
import 'package:rea_dream_ai/services/cache_manager/cache_manager.dart';
import 'package:rea_dream_ai/services/llm_service/llm_service.dart';
import 'package:rea_dream_ai/services/prompt_builder/novel_state_prompt.dart';
import 'package:rea_dream_ai/services/task_executor/novel_continuation_service.dart';
import 'package:rea_dream_ai/services/task_executor/novel_generator_service.dart';
import 'package:rea_dream_ai/services/task_executor/single_illustration_executor.dart';
import 'package:rea_dream_ai/ui/creation/ai_novel_creation/novel_generation_progress_page.dart';

class _NoopLogFile extends Fake implements File {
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
  late Future<String> Function(Map<String, dynamic> requestBody) onLlmRequest;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('novel_quick_wins_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temp.path,
    );
    await ConfigService().init();
    await IOOverrides.runZoned(
      LogService.instance.init,
      createFile: (_) => _NoopLogFile(),
    );
    await ConfigService().modifySettings({
      'languageApis': [
        {
          'id': 'test',
          'name': 'test',
          'url': 'https://test.invalid',
          'concurrencyLimit': 3,
        },
      ],
      'activeLanguageApiId': 'test',
      'writing_novel_content_assistant_prefix': '【助手预填标记】',
    });
    http.runWithClient(
      () => LlmService.instance,
      () => MockClient((request) async {
        final decoded =
            jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;
        final content = await onLlmRequest(decoded);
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

  test('分段公式、动态字数提示与章末摘录提取符合预期', () {
    expect(calculateChapterSegmentCount(1500), 1);
    expect(calculateChapterSegmentCount(2500), 1);
    expect(calculateChapterSegmentCount(2501), 2);
    expect(calculateChapterSegmentCount(4000), 2);
    expect(calculateChapterSegmentCount(6000), 3);

    expect(calculateSegmentTargetWords(3000, 2), 1500);
    final guidance = buildSegmentWordCountGuidance(1500);
    expect(guidance, contains('1500 字'));
    expect(guidance, isNot(contains('2000字以上')));

    final tail = extractChapterTailExcerpt(
      ['第一段很早以前。', '第二段承上启下。', '第三段收尾定格画面。'],
      maxChars: 20,
    );
    expect(tail, '第二段承上启下。\n第三段收尾定格画面。');
  });

  test('大纲生成请求正确携带文风设定，且分段成文注入动态目标字数', () async {
    final capturedBodies = <Map<String, dynamic>>[];
    onLlmRequest = (body) async {
      capturedBodies.add(body);
      return '''```json
{
  "title": "雾港迷踪",
  "introduction": "硬汉侦探故事",
  "background_setting": "蒸汽港城",
  "writing_style": "冷硬派悬疑",
  "main_characters": [],
  "storyline": [
    {"chapter_id": 1, "chapter_title": "雨夜码头", "chapter_summary": "发现线索", "time_span": "一夜", "setting_update": "获得怀表"}
  ]
}
```''';
    };

    await NovelGeneratorService.instance.generateNovelOutline(
      storyPrompt: '码头命案',
      chapterCount: 1,
      wordsPerChapter: 3000,
      writingStyle: '冷硬派黑色侦探风，短句冷峻',
    );

    final outlineMessages = List<Map<String, dynamic>>.from(
      capturedBodies.single['messages'] as List,
    );
    final realOutlineUserMsg = outlineMessages
        .lastWhere((m) => m['role'] == 'user')['content']
        .toString();
    expect(realOutlineUserMsg, contains('冷硬派黑色侦探风，短句冷峻'));

    // 验证 3000 字拆 2 段时，每段提示词目标约为 1500 字而非写死 2000 字以上
    capturedBodies.clear();
    var step = 0;
    onLlmRequest = (body) async {
      capturedBodies.add(body);
      step++;
      if (step == 1) {
        return '{"1":"潜入仓库","2":"发现密信"}';
      }
      return '<textarea>第$step次请求生成的正文段落。</textarea>';
    };

    NovelGeneratorService.instance.clearChapterPlanCache('雾港迷踪', 0);
    final chapterText = await NovelGeneratorService.instance
        .generateChapterContent(
          title: '雾港迷踪',
          backgroundSetting: '蒸汽港城',
          writingStyle: '冷硬派悬疑',
          mainCharacters: const [],
          storyline: const [
            {
              'chapter_id': 1,
              'chapter_title': '雨夜码头',
              'chapter_summary': '发现线索',
            },
          ],
          chapterIndex: 0,
          wordsPerChapter: 3000,
        );

    expect(chapterText, contains('第2次请求生成的正文段落。'));
    expect(chapterText, contains('第3次请求生成的正文段落。'));
    final firstSegmentMessages = List<Map<String, dynamic>>.from(
      capturedBodies[1]['messages'] as List,
    );
    final systemContent = firstSegmentMessages.first['content'].toString();
    expect(systemContent, contains('1500 字'));
    expect(systemContent, isNot(contains('2000字以上')));
  });

  testWidgets('4000字章节在第2段失败后，断点续写精准从第2/2段恢复而非按1500误算为3段', (tester) async {
    await tester.runAsync(
      () => ConfigService().modifySetting(
        'ai_novel_creation_words_per_chapter',
        4000,
      ),
    );
    NovelGeneratorService.instance.clearChapterPlanCache('断点续写测试', 0);

    var segmentCalls = 0;
    var failSecondSegment = true;
    final segmentUserPrompts = <String>[];

    onLlmRequest = (body) async {
      final messages = List<Map<String, dynamic>>.from(
        body['messages'] as List,
      );
      final realUserMsg = messages
          .lastWhere((m) => m['role'] == 'user')['content']
          .toString();
      if (realUserMsg.contains('制定一个写作计划')) {
        return '{"1":"第一段开场调查","2":"第二段揭露真相"}';
      }
      segmentCalls++;
      segmentUserPrompts.add(realUserMsg);
      if (failSecondSegment && segmentCalls >= 2) {
        throw Exception('模拟网络抖动中断');
      }
      return '<textarea>这是成功生成的第$segmentCalls次段落文本。</textarea>';
    };

    await tester.pumpWidget(
      const MaterialApp(
        home: NovelGenerationProgressPage(
          outline: {
            'title': '断点续写测试',
            'background_setting': '现代都市',
            'writing_style': '悬疑',
            'main_characters': [],
            'storyline': [
              {'chapter_title': '迷雾', 'chapter_summary': '调查并揭露真相'},
            ],
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 第 1 段成功，第 2 段重试 3 次后失败（保留已生成第 1 段字数）
    expect(find.textContaining('失败 - 约'), findsOneWidget);
    expect(find.byTooltip('从断点继续生成'), findsOneWidget);

    // 恢复网络并点击“从断点继续生成”
    failSecondSegment = false;
    segmentUserPrompts.clear();
    await tester.tap(find.byTooltip('从断点继续生成'));
    await tester.pumpAndSettle();

    expect(find.textContaining('已完成 - 约'), findsOneWidget);
    expect(find.textContaining('将从第 2 / 2 段开始'), findsOneWidget);
    // 续写应仅请求第 2 段（1 次），且携带第 1 段已生成的文本
    expect(segmentUserPrompts.length, 1);
    expect(segmentUserPrompts.single, contains('2. [当前任务] 第二段揭露真相'));
    expect(segmentUserPrompts.single, contains('这是成功生成的第1次段落文本。'));
  });

  test('AI 续写新章：修正梳理前缀笔误、补齐设定与上章结尾、章内串行传递上段正文', () async {
    final cache = CacheManager();
    final source = await File('${temp.path}/cont_book.txt').writeAsString('正文');
    final (bookId, cachedPath, _) = await cache.createBookCacheInfrastructure(
      source.path,
    );
    final book = Book(
      id: bookId,
      title: '星海航行',
      fileType: 'txt',
      originalPath: source.path,
      cachedPath: cachedPath,
      introduction: '星际冒险简介',
      backgroundSetting: '银河帝国边疆星域',
      writingStyle: '硬科幻写实风',
      characters: [
        CharacterCard(
          id: 'c1',
          name: '舰长-林恩',
          characterName: '林恩',
          identity: '巡洋舰舰长',
        ),
      ],
      chapters: [
        ChapterStructure(
          id: 'ch1',
          title: '第一章 跃迁警报',
          sourceFile: 'cont_book.txt',
          // 留空 timeSpan 以触发 Phase 1 单章总结与全局梳理
          chapterSummary: null,
          timeSpan: null,
          settingUpdate: null,
          lines: [
            LineStructure(
              id: 0,
              text: '巡洋舰穿过星门，雷达突然捕捉到未知的脉冲信号。林恩握紧了扶手，下令全舰进入一级战备状态。',
              sourceInfo: 'txt',
              originalContent: '巡洋舰穿过星门，雷达突然捕捉到未知的脉冲信号。林恩握紧了扶手，下令全舰进入一级战备状态。',
            ),
          ],
        ),
      ],
    );
    await cache.saveBookDetail(book);

    String? reviewUserPrompt;
    String? planUserPrompt;
    final segmentPrompts = <String>[];
    var segIdx = 0;

    onLlmRequest = (body) async {
      final messages = List<Map<String, dynamic>>.from(
        body['messages'] as List,
      );
      final userMsg = messages
          .lastWhere((m) => m['role'] == 'user')['content']
          .toString();

      if (userMsg.contains('请分析以下章节内容并提炼总结')) {
        return '''```json
{
  "chapter_summary": "巡洋舰穿过星门后收到未知脉冲信号，林恩下令一级战备。",
  "time_span": "十分钟",
  "settingUpdate": "",
  "setting_update": "全舰进入一级战备，发现未知脉冲信号。"
}
```''';
      }
      if (userMsg.contains('### 各章节总结')) {
        reviewUserPrompt = userMsg;
        return '''```json
[
  {
    "chapter_id": 1,
    "chapter_title": "第一章 跃迁警报",
    "chapter_summary": "林恩率舰穿过星门后截获未知脉冲信号，全舰进入一级战备。",
    "time_span": "星门跃迁后十分钟",
    "setting_update": "全舰进入一级战备，截获未知脉冲信号。"
  }
]
```''';
      }
      if (userMsg.contains('请给小说生成新章节规划')) {
        planUserPrompt = userMsg;
        return '''```json
{
  "new_chapter": {
    "chapter_title": "第二章 幽灵舰影",
    "chapter_summary": "解析信号并接触废弃战舰",
    "time_span": "两小时",
    "setting_update": "登舰小队出发"
  },
  "writing_plan": [
    "通信官破译脉冲坐标",
    "抵近观察漂浮的残骸"
  ]
}
```''';
      }
      segIdx++;
      segmentPrompts.add(userMsg);
      return '<textarea>【续写第$segIdx段正文内容】</textarea>';
    };

    final result = await NovelContinuationService.instance.runContinuation(
      book: book,
      params: ContinuationParams(
        continuationRequirement: '顺着信号找到一艘幽灵船',
        writingStyleOverride: '硬科幻冷峻风',
        wordsPerChapter: 4000,
      ),
      onPhaseStatus: (_) {},
      onGenerateProgress: (_, __) {},
      isTerminated: () => false,
    );

    // 1) Phase 1 梳理总结的 userPrompt 不应误拼 assistantText
    expect(reviewUserPrompt, isNotNull);
    expect(reviewUserPrompt, isNot(startsWith('【助手预填标记】')));

    // 2) Phase 2 规划包含背景设定、主要角色、前序状态变化、上一章末尾正文
    expect(planUserPrompt, contains('银河帝国边疆星域'));
    expect(planUserPrompt, contains('巡洋舰舰长'));
    expect(planUserPrompt, contains('全舰进入一级战备'));
    expect(planUserPrompt, contains('下令全舰进入一级战备状态'));

    // 3) Phase 3 串行生成：第 2 段能看到第 1 段刚生成的正文以及上一章末尾
    expect(segmentPrompts.length, 2);
    expect(segmentPrompts[0], contains('下令全舰进入一级战备状态'));
    expect(segmentPrompts[1], contains('【续写第1段正文内容】'));
    expect(result.newChapter.lines.map((l) => l.text).join('\n'), contains('【续写第2段正文内容】'));

    // 4) 若续写某一段彻底失败，应抛出异常而非静默拼接残缺章节
    onLlmRequest = (body) async {
      final messages = List<Map<String, dynamic>>.from(
        body['messages'] as List,
      );
      final userMsg = messages
          .lastWhere((m) => m['role'] == 'user')['content']
          .toString();
      if (userMsg.contains('请给小说生成新章节规划')) {
        return '''```json
{
  "new_chapter": {
    "chapter_title": "第三章 危机",
    "chapter_summary": "遭遇伏击",
    "time_span": "一小时",
    "setting_update": "无"
  },
  "writing_plan": ["第一段正常", "第二段故障"]
}
```''';
      }
      if (userMsg.contains('第二段故障')) {
        throw Exception('模拟第二段生成失败');
      }
      return '<textarea>第一段正常正文。</textarea>';
    };

    await expectLater(
      NovelContinuationService.instance.runContinuation(
        book: result.updatedBook,
        params: ContinuationParams(
          continuationRequirement: '遭遇伏击',
          writingStyleOverride: '硬科幻冷峻风',
          wordsPerChapter: 4000,
        ),
        onPhaseStatus: (_) {},
        onGenerateProgress: (_, __) {},
        isTerminated: () => false,
      ),
      throwsException,
    );
  });

  test('整章重写注入全书与前后章上下文，且保存后仅清空被重写章的旧摘要并保留书籍简介', () async {
    final cache = CacheManager();
    final source = await File('${temp.path}/rewrite_book.txt').writeAsString('正文');
    final (bookId, cachedPath, _) = await cache.createBookCacheInfrastructure(
      source.path,
    );
    final book = Book(
      id: bookId,
      title: '灰烬编年史',
      fileType: 'txt',
      originalPath: source.path,
      cachedPath: cachedPath,
      introduction: '核心书籍简介不可丢失',
      backgroundSetting: '被灰烬覆盖的蒸汽大陆',
      writingStyle: '深沉史诗风',
      characters: [
        CharacterCard(id: 'c1', name: '主角-亚伦', characterName: '亚伦'),
      ],
      chapters: [
        ChapterStructure(
          id: 'ch1',
          title: '第一章 启程',
          sourceFile: 'rewrite_book.txt',
          chapterSummary: '亚伦离开故乡前往王都',
          timeSpan: '第一日',
          settingUpdate: '亚伦获得古铜罗盘',
          lines: [
            LineStructure(
              id: 0,
              text: '亚伦收好古铜罗盘，踏上了通往北境的列车。',
              sourceInfo: 'txt',
              originalContent: '亚伦收好古铜罗盘，踏上了通往北境的列车。',
            ),
          ],
        ),
        ChapterStructure(
          id: 'ch2',
          title: '第二章 列车偶遇',
          sourceFile: 'rewrite_book.txt',
          chapterSummary: '旧的第二章摘要',
          timeSpan: '第二日',
          settingUpdate: '旧的第二章状态变化',
          lines: [
            LineStructure(
              id: 1,
              text: '列车上平淡无奇的一天。',
              sourceInfo: 'txt',
              originalContent: '列车上平淡无奇的一天。',
            ),
          ],
        ),
        ChapterStructure(
          id: 'ch3',
          title: '第三章 抵达终点',
          sourceFile: 'rewrite_book.txt',
          chapterSummary: '列车抵达北境车站，亚伦与神秘信使接头',
          timeSpan: '第三日',
          settingUpdate: '无',
          lines: [
            LineStructure(
              id: 2,
              text: '列车缓缓驶入终点站。',
              sourceInfo: 'txt',
              originalContent: '列车缓缓驶入终点站。',
            ),
          ],
        ),
      ],
    );
    await cache.saveBookDetail(book);

    String? capturedPlanPrompt;
    String? capturedContPrompt;
    onLlmRequest = (body) async {
      final messages = List<Map<String, dynamic>>.from(
        body['messages'] as List,
      );
      final userMsg = messages
          .lastWhere((m) => m['role'] == 'user')['content']
          .toString();
      if (userMsg.contains('重写要求是')) {
        capturedPlanPrompt = userMsg;
        return '{"new_title":"第二章 暗影潜伏","writing_plan":["描写车厢内的异常窥视"]}';
      }
      capturedContPrompt = userMsg;
      return '<textarea>重写后的第二章惊险正文。</textarea>';
    };

    final rewriteResult = await TextModificationExecutor.instance.rewriteChapter(
      originalContent: '列车上平淡无奇的一天。',
      userRequirement: '增加悬疑暗杀危机',
      book: book,
      chapterIndex: 1,
    );

    expect(capturedPlanPrompt, contains('被灰烬覆盖的蒸汽大陆'));
    expect(capturedPlanPrompt, contains('深沉史诗风'));
    expect(capturedPlanPrompt, contains('亚伦获得古铜罗盘'));
    expect(capturedPlanPrompt, contains('踏上了通往北境的列车'));
    expect(capturedPlanPrompt, contains('亚伦与神秘信使接头'));
    expect(capturedContPrompt, contains('被灰烬覆盖的蒸汽大陆'));

    final updatedBook = await cache.updateChapterContent(
      bookId: book.id,
      chapterId: 'ch2',
      newTitle: rewriteResult.newTitle,
      newContent: rewriteResult.newContent,
    );

    expect(updatedBook, isNotNull);
    expect(updatedBook!.introduction, '核心书籍简介不可丢失');
    // 第一章与第三章摘要保留，被重写的第二章旧摘要与旧状态已清空以待重新提炼
    expect(updatedBook.chapters[0].chapterSummary, '亚伦离开故乡前往王都');
    expect(updatedBook.chapters[0].settingUpdate, '亚伦获得古铜罗盘');
    expect(updatedBook.chapters[1].title, '第二章 暗影潜伏');
    expect(updatedBook.chapters[1].chapterSummary, isNull);
    expect(updatedBook.chapters[1].timeSpan, isNull);
    expect(updatedBook.chapters[1].settingUpdate, isNull);
    expect(updatedBook.chapters[2].chapterSummary, '列车抵达北境车站，亚伦与神秘信使接头');
  });
}
