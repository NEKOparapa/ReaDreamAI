import 'dart:math';

/// 默认每段规划基准字数。
const int defaultWordsPerSegment = 2500;

/// 根据章节目标总字数计算分段数量，确保全流程分段口径一致。
int calculateChapterSegmentCount(
  int wordsPerChapter, {
  int wordsPerSegment = defaultWordsPerSegment,
}) {
  final safeWords = max(1, wordsPerChapter);
  final safeUnit = max(1, wordsPerSegment);
  return max(1, (safeWords / safeUnit).ceil());
}

/// 根据章节目标总字数与实际分段数量，计算单段目标字数。
int calculateSegmentTargetWords(int wordsPerChapter, int segmentCount) {
  final safeWords = max(100, wordsPerChapter);
  final safeSegments = max(1, segmentCount);
  return max(100, (safeWords / safeSegments).round());
}

/// 构建动态的单段篇幅约束提示词，替代原先写死的“2000字以上”。
String buildSegmentWordCountGuidance(int targetWords) {
  final safeTarget = max(100, targetWords);
  final minWords = max(80, (safeTarget * 0.85).round());
  final maxWords = max(minWords + 40, (safeTarget * 1.15).round());
  return '篇幅控制: 本段目标字数约为 $safeTarget 字（建议控制在 $minWords～$maxWords 字左右），'
      '请围绕当前写作指引充分展开细节与情绪，不要敷衍简略，也不要过度注水偏离目标篇幅。';
}

/// 提取章节末尾不超过 [maxChars] 的原文片段，用于跨章节正文衔接。
String extractChapterTailExcerpt(
  Iterable<String> lineTexts, {
  int maxChars = 1000,
}) {
  final nonEmpty = lineTexts
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  if (nonEmpty.isEmpty || maxChars <= 0) return '';

  final selected = <String>[];
  var total = 0;
  for (var i = nonEmpty.length - 1; i >= 0; i--) {
    final line = nonEmpty[i];
    final addedLength = selected.isEmpty ? line.length : line.length + 1;
    if (total + addedLength > maxChars && selected.isNotEmpty) {
      break;
    }
    if (total + addedLength > maxChars && selected.isEmpty) {
      selected.insert(0, '…${line.substring(line.length - maxChars)}');
      break;
    }
    selected.insert(0, line);
    total += addedLength;
  }
  return selected.join('\n');
}

/// 大纲和章节总结沿用旧存档的 setting_update 字符串字段。
const chapterStateChangeDescription =
    '本章结束时仍影响后续剧情的状态变化。按需写明角色身心、能力、关系、知情范围、目标与承诺、'
    '物品归属、世界规则或伏笔的变化。尽量交代变化前后，避免复述情节。用一个字符串记录，无变化填“无”。';

const chapterStateGuidance =
    '按时间顺序承接前序章节的状态变化（setting_update），同一事项以最近一次变化为准，区分各角色已知的信息。'
    '本章的变化应随剧情逐步发生，不要在开场就当作既成事实，也不要提前写出后续章节的变化。';

/// 仅列出本章之前的变化，避免将当前或未来的计划混入已有状态。
String buildPreviousStateChanges(
  List<Map<String, dynamic>> storyline,
  int chapterIndex,
) {
  final changes = <String>[];
  for (var i = 0; i < chapterIndex; i++) {
    final change = storyline[i]['setting_update']?.toString().trim() ?? '';
    if (change.isEmpty || change == '无') continue;
    changes.add('第 ${i + 1} 章：$change');
  }
  if (changes.isEmpty) return '';
  return '### 前序章节的状态变化\n${changes.join('\n')}\n';
}
