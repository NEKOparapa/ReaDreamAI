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
