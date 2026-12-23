import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rea_dream_ai/base/config_service.dart';
import 'package:rea_dream_ai/models/book.dart';
import 'package:rea_dream_ai/services/cache_manager/cache_manager.dart';
import 'package:rea_dream_ai/services/prompt_builder/novel_state_prompt.dart';
import 'package:rea_dream_ai/ui/creation/ai_novel_creation/edit_and_generate_page.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final config = ConfigService();
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('novel_state_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temp.path,
    );
    await config.init();
  });

  tearDownAll(() async {
    await temp.delete(recursive: true);
  });

  testWidgets('旧大纲的 setting_update 在状态变化栏中显示并可编辑', (tester) async {
    await tester.runAsync(
      () => config.modifySettings({
        'ai_novel_creation_storyline': [
          {'chapter_id': 1, 'setting_update': '引入新物品[钥匙]'},
        ],
      }),
    );
    await tester.pumpWidget(const MaterialApp(home: EditAndGeneratePage()));
    final field = find.widgetWithText(TextFormField, '状态变化');
    expect(field, findsOneWidget);
    expect(find.text('引入新物品[钥匙]'), findsOneWidget);
    await tester.enterText(field, '钥匙已归还店长');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await config.save();
      await config.load();
    });
    final chapters = config.getSetting<List>('ai_novel_creation_storyline', []);
    expect(chapters.single['setting_update'], '钥匙已归还店长');
  });

  test('仅按顺序传递前章有效变化，兼容缺失、空白及无变化的记录', () {
    final storyline = <Map<String, dynamic>>[
      {'setting_update': '引入新物品[钥匙]'},
      {},
      {'setting_update': '  '},
      {'setting_update': '无'},
      {'setting_update': '钥匙已归还店长'},
      {'setting_update': '本章变化'},
      {'setting_update': '未来变化'},
    ];
    expect(buildPreviousStateChanges(storyline, 0), isEmpty);
    final history = buildPreviousStateChanges(storyline, 5);
    expect(history, contains('第 1 章：引入新物品[钥匙]\n第 5 章：钥匙已归还店长'));
    expect(history, isNot(contains('本章变化')));
    expect(history, isNot(contains('未来变化')));
  });

  test('编辑旧书正文后保留各章的 settingUpdate', () async {
    final cache = CacheManager();
    final source = await File('${temp.path}/book.txt').writeAsString('旧书');
    final (id, path, _) = await cache.createBookCacheInfrastructure(
      source.path,
    );
    final book = Book.fromJson({
      'id': id,
      'title': '旧书',
      'fileType': 'txt',
      'originalPath': source.path,
      'cachedPath': path,
      'chapters': [
        for (var i = 0; i < 2; i++)
          {
            'id': 'ch$i',
            'title': '章节$i',
            'sourceFile': 'book.txt',
            'chapterSummary': '旧摘要$i',
            'timeSpan': '一天',
            'settingUpdate': '旧记录$i',
            'lines': [
              {
                'id': i,
                'text': '原文',
                'sourceInfo': 'txt',
                'originalContent': '原文',
              },
            ],
          },
      ],
    });
    await cache.saveBookDetail(book);
    await cache.updateTextInRange(
      bookId: id,
      chapterId: 'ch1',
      startLineId: 1,
      endLineId: 1,
      newContent: '修订',
    );
    final chapters = (await cache.loadBookDetail(id))!.chapters;
    expect(chapters.last.lines.single.text, '修订');
    expect(chapters.first.timeSpan, '一天');
    expect(chapters.map((ch) => ch.toJson()['settingUpdate']), [
      '旧记录0',
      '旧记录1',
    ]);
  });
}
