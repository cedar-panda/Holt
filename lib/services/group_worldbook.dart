import '../memory/database.dart';
import '../models/context_mode.dart';
import '../models/group_chat.dart';
import 'group_chat_engine.dart';
import 'locale_strings.dart';
import 'rp_worldbook_service.dart';

/// RP 群聊可以用的一本世界書：某位成員的，或群自己的。
class GroupWorldbookSource {
  const GroupWorldbookSource({
    required this.ownerId,
    required this.continuityId,
    required this.label,
    this.departed = false,
  });

  /// 成員角色 ID，或 [GroupChat.worldbookOwnerIdFor] 的群擁有者 ID。
  final String ownerId;
  final String continuityId;
  final String label;

  /// 這本的主人已經離開群聊；書照用，畫面標一句。
  final bool departed;

  bool get isGroupBook => ownerId.startsWith('group:');
}

/// RP 群聊的世界書：
/// - 窗口綁一本共用（成員的或群的），開窗時選；
/// - 成員可個別改讀群世界書，原本那本保留；
/// - 成員自己的世界書在群裡只讀不寫，回到單聊 RP 不會混進群裡的劇情。
abstract final class GroupWorldbook {
  static GroupWorldbookSource groupSource(GroupChat group) =>
      GroupWorldbookSource(
        ownerId: group.worldbookOwnerId,
        continuityId: GroupChat.worldbookContinuityId,
        label: L.pick(en: 'Group worldbook', zhTW: '群世界書', zhCN: '群世界书'),
      );

  /// 成員的世界書跟著他的預設故事線（沒有就用 main）。
  static Future<String> _memberContinuity(String characterId) async {
    final storylines = await DatabaseHelper.getRpStorylines(characterId);
    for (final storyline in storylines) {
      if (storyline['is_default'] == 1) {
        return storyline['id']?.toString() ?? 'main';
      }
    }
    return 'main';
  }

  static Future<bool> _hasEntries(String ownerId, String continuityId) async =>
      (await RpWorldbookService.listEntries(
        characterId: ownerId,
        continuityId: continuityId,
        includeArchived: false,
      )).isNotEmpty;

  /// 開 RP 窗口時可選的書：有內容的成員世界書，最後是群世界書（永遠可選）。
  static Future<List<GroupWorldbookSource>> candidates(
    GroupChat group,
    Map<String, Map<String, dynamic>> charactersById,
  ) async {
    final sources = <GroupWorldbookSource>[];
    for (final member in group.members) {
      final continuity = await _memberContinuity(member.characterId);
      if (!await _hasEntries(member.characterId, continuity)) continue;
      final name = GroupChatEngine.memberDisplayName(
        charactersById[member.characterId],
      );
      sources.add(
        GroupWorldbookSource(
          ownerId: member.characterId,
          continuityId: continuity,
          label: L.pick(
            en: "$name's worldbook",
            zhTW: '$name 的世界書',
            zhCN: '$name 的世界书',
          ),
        ),
      );
    }
    sources.add(groupSource(group));
    return sources;
  }

  /// 這位成員在這個窗口實際讀哪一本。
  static Future<GroupWorldbookSource> sourceFor({
    required GroupChat group,
    required GroupConversation conversation,
    required GroupChatMember member,
    required Map<String, Map<String, dynamic>> charactersById,
  }) async {
    final owner = conversation.worldbookOwnerId.trim();
    if (member.useGroupWorldbook ||
        owner.isEmpty ||
        owner == group.worldbookOwnerId) {
      return groupSource(group);
    }
    final name = GroupChatEngine.memberDisplayName(charactersById[owner]);
    final departed = group.memberFor(owner) == null;
    return GroupWorldbookSource(
      ownerId: owner,
      continuityId: await _memberContinuity(owner),
      departed: departed,
      label: departed
          ? L.pick(
              en: "$name's worldbook (left the group)",
              zhTW: '來自已離開的 $name 的世界書',
              zhCN: '来自已离开的 $name 的世界书',
            )
          : L.pick(
              en: "$name's worldbook",
              zhTW: '$name 的世界書',
              zhCN: '$name 的世界书',
            ),
    );
  }

  /// 每輪另外帶的世界書段落（request-only），不碰快取前綴。
  /// 日常窗口不讀世界書。
  static Future<String> recallFor({
    required GroupChat group,
    required GroupConversation conversation,
    required GroupChatMember member,
    required Map<String, Map<String, dynamic>> charactersById,
    required String query,
  }) async {
    if (conversation.chatMode != ContextMode.rp) return '';
    final source = await sourceFor(
      group: group,
      conversation: conversation,
      member: member,
      charactersById: charactersById,
    );
    final lore = await RpWorldbookService.recallPrompt(
      characterId: source.ownerId,
      continuityId: source.continuityId,
      query: query,
    );
    if (lore.trim().isEmpty) return '';
    return L.pick(
      en: '[Worldbook in use: ${source.label}]\n$lore',
      zhTW: '【目前使用的世界書：${source.label}】\n$lore',
      zhCN: '【目前使用的世界书：${source.label}】\n$lore',
    );
  }
}
