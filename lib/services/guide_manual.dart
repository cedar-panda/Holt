import 'dart:convert';
import 'dart:math';

import 'locale_strings.dart';
import 'recall_text_matcher.dart';
import 'settings/guide_settings.dart';

class GuideManualSection {
  const GuideManualSection({
    required this.id,
    required this.title,
    required this.keywords,
    required this.body,
    required this.question,
  });

  final String id;
  final String title;
  final List<String> keywords;
  final String body;
  final String question;

  /// 標題、關鍵詞與推薦問題：這一段到底在講什麼。
  String get headText => '$title\n${keywords.join('、')}\n$question';

  String get searchableText => '$headText\n$body';

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'keywords': keywords,
    'body': body,
    'question': question,
  };
}

/// Holt 內置指南。它是可版本化的產品資料，不與 RP prompt 放在一起。
abstract final class GuideManual {
  static List<GuideManualSection> get sections => <GuideManualSection>[
    GuideManualSection(
      id: 'start',
      title: L.pick(en: 'Starting a chat', zhTW: '開始一段對話', zhCN: '开始一段对话'),
      keywords: L
          .pick(
            en: 'start,create character,character card,new chat,heartbeat',
            zhTW: '開始,建立角色,新增身分,人設卡,新窗口,新對話,心跳',
            zhCN: '开始,建立角色,新增身份,人设卡,新窗口,新对话,心跳',
          )
          .split(','),
      body: L.pick(
        en: 'Create or import a character card first. Select that character on Home, then tap the heartbeat to open a new window. A window keeps the mode, user identity and story line chosen when it was created.',
        zhTW:
            '先建立或匯入一張角色人設卡。在首頁選中角色後，點擊心跳即可開啟新窗口。窗口建立時會固定當下的日常／RP 模式、使用者身分與故事線，之後切換全域模式不會改寫舊窗口。',
        zhCN:
            '先建立或导入一张角色人设卡。在首页选中角色后，点击心跳即可开启新窗口。窗口建立时会固定当下的日常／RP 模式、用户身份与故事线，之后切换全局模式不会改写旧窗口。',
      ),
      question: L.pick(
        en: 'How do I start an RP?',
        zhTW: '怎麼開始一段 RP？',
        zhCN: '怎么开始一段 RP？',
      ),
    ),
    GuideManualSection(
      id: 'whats_new',
      title: L.pick(
        en: 'What\'s new in 3.0',
        zhTW: '3.0 新增了什麼',
        zhCN: '3.0 新增了什么',
      ),
      keywords: L
          .pick(
            en: 'what is new,new features,update,3.0',
            zhTW: '新功能,新增,更新了什麼,這一版,這個版本,3.0',
            zhCN: '新功能,新增,更新了什么,这一版,这个版本,3.0',
          )
          .split(','),
      body: L.pick(
        en: 'Dual Daily & RP modes with parallel storylines and auto-maintained worldbooks. Characters can autonomously update their own card with diff view and one-tap undo. Group chats with 2–5 characters on different models, each keeping their own memories of the group. Sensing: the weather where you are, plus body sense from Apple Watch and Reminders on iPhone. A mood calendar with journals. In one-to-one chat: swipe to quote, stamps on bubbles, a kaomoji library and voice strips. Typing and memory during calls. QR relay between devices. More providers and estimated cost. New backgrounds, and openings for festivals and the 24 solar terms. Ask me about any of these for where it is and how to use it.',
        zhTW:
            '日常／RP 雙軌模式：同一角色可開多條故事線，背景自動維護世界書、人物關係與時間線。角色人設卡自主更新：可比對差異並一鍵撤銷。群聊：2～5 位角色一起聊，各用各的模型，也各自記得群裡的事。感知：你那邊的天氣；iPhone 還有 Apple Watch 的身體數據、提醒事項。生活：心情日曆和手帳。單聊：右滑引用、在氣泡上貼貼、顏文字庫、語音條。通話中可以打字，也會寫入記憶。換機用 QR 接力。多了幾個模型來源，用量頁會估算費用。主題工坊有新的背景特效，還有節日與二十四節氣開屏。想知道哪一個放在哪裡、怎麼用，直接問我那個名字就好。',
        zhCN:
            '日常／RP 双轨模式：同一角色可开多条故事线，后台自动维护世界书、人物关系与时间线。角色人设卡自主更新：可比对差异并一键撤销。群聊：2～5 位角色一起聊，各用各的模型，也各自记得群里的事。感知：你那边的天气；iPhone 还有 Apple Watch 的身体数据、提醒事项。生活：心情日历和手帐。单聊：右滑引用、在气泡上贴贴、颜文字库、语音条。通话中可以打字，也会写入记忆。换机用 QR 接力。多了几个模型来源，用量页会估算费用。主题工坊有新的背景特效，还有节日与二十四节气开屏。想知道哪一个放在哪里、怎么用，直接问我那个名字就好。',
      ),
      question: L.pick(
        en: 'What\'s new in this version?',
        zhTW:
            '這一版多了哪些新功能？',
        zhCN:
            '这一版多了哪些新功能？',
      ),
    ),
    GuideManualSection(
      id: 'modes',
      title: L.pick(
        en: 'Daily and RP modes',
        zhTW: '日常與 RP 模式',
        zhCN: '日常与 RP 模式',
      ),
      keywords: L
          .pick(
            en: 'daily,rp,mode,switch,profile,window',
            zhTW: '日常,RP,模式,切換,全域,單角色,檔案,窗口',
            zhCN: '日常,RP,模式,切换,全局,单角色,档案,窗口',
          )
          .split(','),
      body: L.pick(
        en: 'Daily and RP are separate context lanes. Existing windows never change mode. RP uses its own memories, summaries, timeline, relationships, worldbook and story-line state. The app does not add an RP-writing style prompt; the character card remains in control of roleplay style.',
        zhTW:
            '日常與 RP 是分離的上下文軌道，既有窗口不會被改變模式。RP 使用獨立的記憶、摘要、時間線、人物關係、世界書與故事線狀態。Holt 不會額外注入規定演繹風格的 RP prompt，演繹方式仍由角色卡與你的對話決定。',
        zhCN:
            '日常与 RP 是分离的上下文轨道，已有窗口不会被改变模式。RP 使用独立的记忆、摘要、时间线、人物关系、世界书与故事线状态。Holt 不会额外注入规定演绎风格的 RP prompt，演绎方式仍由角色卡与你的对话决定。',
      ),
      question: L.pick(
        en: 'What is the difference between Daily and RP?',
        zhTW: '日常與 RP 有什麼不同？',
        zhCN: '日常与 RP 有什么不同？',
      ),
    ),
    GuideManualSection(
      id: 'context',
      title: L.pick(
        en: 'Memory and summaries',
        zhTW: '記憶、摘要與時間線',
        zhCN: '记忆、摘要与时间线',
      ),
      keywords: L
          .pick(
            en: 'memory,summary,timeline,recall,tag,context',
            zhTW: '記憶,摘要,時間線,召回,標籤,上下文,待確認,做夢,觸發詞,免確認',
            zhCN: '记忆,摘要,时间线,召回,标签,上下文,待确认,做梦,触发词,免确认',
          )
          .split(','),
      body: L.pick(
        en: 'Memory stores reusable facts; a summary preserves the causal flow of a window or story line; the timeline records dated or ordered events. Older summaries may become tagged recall records while the most recent summaries remain directly available. Brand-new memories can be saved without asking (Memory → Save without confirmation); possible duplicates, deletions and merges always wait for you. Each memory carries the full date, and its text and trigger words can be edited by tapping it. A new window starts clean: choose Continue this chat on an empty window if you want to carry over an earlier one.',
        zhTW:
            '記憶保存可重用的事實；摘要保留窗口或故事線的因果脈絡；時間線記錄具有日期或先後順序的事件。較舊摘要可轉為帶召回標籤的索引，近期摘要則直接保留。全新的記憶可以設成直接寫入（側邊欄「記憶」的「新記憶免確認」），疑似重複、刪除與合併一律等你確認。每條記憶都帶完整年月日，點開就能改內容和觸發詞。新窗口不會自動帶入舊對話，想接著聊就在空窗口點「繼續這段對話」，自己選要接哪一個。',
        zhCN:
            '记忆保存可重用的事实；摘要保留窗口或故事线的因果脉络；时间线记录具有日期或先后顺序的事件。较旧摘要可转为带召回标签的索引，近期摘要则直接保留。全新的记忆可以设成直接写入（侧边栏“记忆”的“新记忆免确认”），疑似重复、删除与合并一律等你确认。每条记忆都带完整年月日，点开就能改内容和触发词。新窗口不会自动带入旧对话，想接着聊就在空窗口点“继续这段对话”，自己选要接哪一个。',
      ),
      question: L.pick(
        en: 'How do memory, summaries and the timeline work?',
        zhTW: '記憶、摘要和時間線怎麼運作？',
        zhCN: '记忆、摘要和时间线怎么运作？',
      ),
    ),
    GuideManualSection(
      id: 'group_chat',
      title: L.pick(
        en: 'Group chat',
        zhTW:
            '群聊',
        zhCN:
            '群聊',
      ),
      keywords: L
          .pick(
            en: 'group chat,members,nickname,talkativeness,red packet,unsend,multiple characters',
            zhTW: '群聊,建群,群設定,多角色,成員,群暱稱,健談度,發言順序,紅包,轉帳,撤回,群世界書',
            zhCN: '群聊,建群,群设置,多角色,成员,群昵称,健谈度,发言顺序,红包,转账,撤回,群世界书',
          )
          .split(','),
      body: L.pick(
        en: 'Switch to Groups at the top of the Characters page and create a group with 2–5 characters. In group settings, tap a member to set their model, group nickname, talkativeness and how much one-to-one memory they bring: Isolated, Tacit (they know but will not say it) or Full. Talkativeness decides who speaks first when nobody is mentioned; tap @name below to pick someone. Daily and RP groups are separate: changing the mode opens a new window and keeps the old one. RP groups can share a group worldbook. The plus panel holds images, stickers, transfers and red packets. Characters may unsend a message; tap the notice to restore it.',
        zhTW:
            '在角色頁頂部切到「群聊」，新建群聊，選 2～5 位角色。群設定裡點成員展開，可以各自設定模型、群暱稱、健談度，以及 1v1 記憶：「隔離」不帶、「默契」心裡知道但不說、「全開」可以直接提。沒人被 @ 時由健談度決定誰先開口；想指定就點下方的「@角色」。群聊也分日常與 RP，改模式會開新窗口、舊窗口保留；RP 群可以共用一本群世界書。加號裡有圖片、表情包、轉帳和紅包。角色可能會撤回訊息，點那行提示就能恢復。',
        zhCN:
            '在角色页顶部切到“群聊”，新建群聊，选 2～5 位角色。群设置里点成员展开，可以各自设置模型、群昵称、健谈度，以及 1v1 记忆：“隔离”不带、“默契”心里知道但不说、“全开”可以直接提。没人被 @ 时由健谈度决定谁先开口；想指定就点下方的“@角色”。群聊也分日常与 RP，改模式会开新窗口、旧窗口保留；RP 群可以共用一本群世界书。加号里有图片、表情包、转账和红包。角色可能会撤回消息，点那行提示就能恢复。',
      ),
      question: L.pick(
        en: 'How do I create a group chat?',
        zhTW:
            '怎麼建立群聊？',
        zhCN:
            '怎么建立群聊？',
      ),
    ),
    GuideManualSection(
      id: 'group_memory',
      title: L.pick(
        en: 'Group memory and summaries',
        zhTW:
            '群記憶與群摘要',
        zhCN:
            '群记忆与群摘要',
      ),
      keywords: L
          .pick(
            en: 'group memory,group summary,who remembers,memory circle,isolate',
            zhTW: '群記憶,群摘要,關於誰,誰記得,群聊記憶,隔離群消息,接續窗口',
            zhCN: '群记忆,群摘要,关于谁,谁记得,群聊记忆,隔离群消息,接续窗口',
          )
          .split(','),
      body: L.pick(
        en: 'Each group memory records who it is about and who remembers it; tap a memory card to edit both. Back in a one-to-one chat, a character can recall the group moments they remember when you mention the group or someone in it. To stop that for one window, turn on Isolate group messages in the window panel at the upper right. Group memories on a character\'s memory page opens a circle showing who they share memories with. The group summary panel sets how many messages trigger a summary, and also has manual summary, long screenshot, continue from here and continuing an earlier window.',
        zhTW:
            '每條群記憶都記著「關於誰」和「誰記得」，點記憶卡可以改。回到單聊時，你提到那個群或群裡的人，角色會想起自己記得的部分；某個窗口不想帶群裡的事，就在右上角的窗口面板打開「隔離群消息」。角色記憶頁的「群聊記憶」會畫出這位角色跟誰有共同回憶，點人就能看。群摘要面板可以設定每幾條摘要一次，也能手動摘要、長截圖、繼續在這聊，或接續之前的群窗口。',
        zhCN:
            '每条群记忆都记着“关于谁”和“谁记得”，点记忆卡可以改。回到单聊时，你提到那个群或群里的人，角色会想起自己记得的部分；某个窗口不想带群里的事，就在右上角的窗口面板打开“隔离群消息”。角色记忆页的“群聊记忆”会画出这位角色跟谁有共同回忆，点人就能看。群摘要面板可以设置每几条摘要一次，也能手动摘要、长截图、继续在这聊，或接续之前的群窗口。',
      ),
      question: L.pick(
        en: 'Will characters remember group chats?',
        zhTW:
            '角色會記得群裡聊過的事嗎？',
        zhCN:
            '角色会记得群里聊过的事吗？',
      ),
    ),
    GuideManualSection(
      id: 'storylines',
      title: L.pick(en: 'RP story lines', zhTW: 'RP 故事線', zhCN: 'RP 故事线'),
      keywords: L
          .pick(
            en: 'story line,chapter,continue,branch,plot archive',
            zhTW: '故事線,主線,篇章,續寫,分支,劇情檔案,多主線',
            zhCN: '故事线,主线,篇章,续写,分支,剧情档案,多主线',
          )
          .split(','),
      body: L.pick(
        en: 'One character can keep separate RP story lines. Their summaries, memories, timeline, relationships, worldbook and story states are scoped to the selected line. Continue a chapter to stay on the same line; create a new chapter when you want another window without rewriting the older one.',
        zhTW:
            '同一角色可以保有彼此獨立的 RP 故事線。摘要、記憶、時間線、人物關係、世界書與劇情狀態會綁定所選故事線。「繼續篇章」沿用原線；「開啟新篇章」建立新的窗口，不改寫舊窗口。',
        zhCN:
            '同一角色可以保有彼此独立的 RP 故事线。摘要、记忆、时间线、人物关系、世界书与剧情状态会绑定所选故事线。“继续篇章”沿用原线；“开启新篇章”建立新的窗口，不改写旧窗口。',
      ),
      question: L.pick(
        en: 'How do I create or switch story lines?',
        zhTW: '怎麼建立或切換故事線？',
        zhCN: '怎么建立或切换故事线？',
      ),
    ),
    GuideManualSection(
      id: 'character_growth',
      title: L.pick(
        en: 'Characters editing their own card',
        zhTW:
            '角色自己改人設',
        zhCN:
            '角色自己改人设',
      ),
      keywords: L
          .pick(
            en: 'autonomous profile editing,self edit,profile changes,undo',
            zhTW: '檔案自主更改,自己改人設,修改人設,角色成長,撤銷,修改差異',
            zhCN: '档案自主更改,自己改人设,修改人设,角色成长,撤销,修改差异',
          )
          .split(','),
      body: L.pick(
        en: 'Turn on autonomous profile editing on the character card; Daily and RP each have their own switch. After talking it over with you, the character can write the change into the card for that mode. The chat then shows a line with View / Undo, where you can compare before and after. It takes effect in a new window or after you continue the conversation, and never touches your own remark.',
        zhTW:
            '在角色人設卡打開「檔案自主更改」，日常與 RP 各有一個開關。角色跟你商量好之後，可以把改變寫進該模式的檔案；聊天裡會出現一行「查看／撤銷」，點開能對照改前改後，不喜歡就撤銷。開新窗口或「繼續這段對話」後才生效，你自己寫的備注不會被動到。',
        zhCN:
            '在角色人设卡打开“档案自主更改”，日常与 RP 各有一个开关。角色跟你商量好之后，可以把改变写进该模式的档案；聊天里会出现一行“查看／撤销”，点开能对照改前改后，不喜欢就撤销。开新窗口或“继续这段对话”后才生效，你自己写的备注不会被动到。',
      ),
      question: L.pick(
        en: 'Can a character change their own card?',
        zhTW:
            '角色可以自己修改人設嗎？',
        zhCN:
            '角色可以自己修改人设吗？',
      ),
    ),
    GuideManualSection(
      id: 'backup',
      title: L.pick(
        en: 'Backup and device transfer',
        zhTW: '備份與裝置同步',
        zhCN: '备份与设备同步',
      ),
      keywords: L
          .pick(
            en: 'backup,restore,import,export,wifi,sync,device',
            zhTW: '備份,恢復,匯入,匯出,Wi-Fi,同步,設備,裝置,換手機,接力,QR,掃碼,舊對話',
            zhCN: '备份,恢复,导入,导出,Wi-Fi,同步,设备,装置,换手机,接力,QR,扫码,旧对话',
          )
          .split(','),
      body: L.pick(
        en: 'A full backup includes the database, portable preferences and app-owned media, but excludes API secrets and device-local runtime state. To move to another device, open Backup on My → one-time Wi-Fi device sync on both: one shows a QR code, the other scans it. The data is encrypted, and Holt compares both sides and warns you before anything is overwritten. It replaces the receiving device\'s data and does not merge the two; you can restore the state from before the sync for 24 hours. Keep both pages open until the sending device says the other side has applied it. Chats from ChatGPT, Claude, Gemini and Grok can be added with Import external chats, along with Claude\'s memories. Before replacing or reinstalling a build, make and verify a backup; never uninstall or clear app data when the goal is an in-place update.',
        zhTW:
            '完整備份包含資料庫、可攜式偏好與 App 管理的媒體，但不包含 API 密鑰與裝置瞬時狀態。換手機時，兩台連同一個 Wi-Fi，在「我的」的備份裡都打開「Wi-Fi單次設備同步」：一台顯示 QR，另一台掃碼。資料會加密，套用前會先比對兩邊、有東西會被蓋掉就提醒你。它是整份覆蓋，不會合併兩台各自的新內容；套用後 24 小時內可以還原同步前的狀態。等發送那台說對方已經套用，再離開頁面。ChatGPT、Claude、Gemini、Grok 的舊對話可以用「匯入外部對話」加進來，Claude 的記憶也可以。覆蓋版本前應先建立並驗證備份；若目標是保留資料更新，不要解除安裝或清除 App 資料。',
        zhCN:
            '完整备份包含数据库、可携式偏好与 App 管理的媒体，但不包含 API 密钥与设备瞬时状态。换手机时，两台连同一个 Wi-Fi，在“我的”的备份里都打开“Wi-Fi单次设备同步”：一台显示 QR，另一台扫码。数据会加密，应用前会先比对两边、有东西会被盖掉就提醒你。它是整份覆盖，不会合并两台各自的新内容；应用后 24 小时内可以还原同步前的状态。等发送那台说对方已经应用，再离开页面。ChatGPT、Claude、Gemini、Grok 的旧对话可以用“导入外部对话”加进来，Claude 的记忆也可以。覆盖版本前应先建立并验证备份；若目标是保留数据更新，不要卸载或清除 App 数据。',
      ),
      question: L.pick(
        en: 'How do I back up or sync my data?',
        zhTW: '如何備份與同步資料？',
        zhCN: '如何备份与同步数据？',
      ),
    ),
    GuideManualSection(
      id: 'body_sense',
      title: L.pick(
        en: 'Body sense',
        zhTW:
            '身體感知',
        zhCN:
            '身体感知',
      ),
      keywords: L
          .pick(
            en: 'body sense,apple watch,heart rate,sleep,steps,hrv,health,pulse,blood oxygen',
            zhTW: '身體感知,Apple Watch,手錶,心率,心跳,睡眠,步數,血氧,呼吸,運動,健康,脈搏',
            zhCN: '身体感知,Apple Watch,手表,心率,心跳,睡眠,步数,血氧,呼吸,运动,健康,脉搏',
          )
          .split(','),
      body: L.pick(
        en: 'iPhone only. On My, tap the body line under your name and choose Let them feel me. Holt reads what your watch writes to the Health app: heart rate, HRV, sleep, activity, blood oxygen and breathing rate. Each group has its own switch at the upper right of that page. The character then notices how you are, and may check your pulse, which shows as a small notice. Works in Daily one-to-one chat; calls only get the brief version, and RP and group chats get none. With a reading from the last 20 minutes, the heartbeat line on Home follows your own heart rate. Readings are not saved in backups; what a character notices is sent with that message to the model provider you use. Not medical advice.',
        zhTW:
            'iPhone 限定。在「我的」點名字下面那行身體小字，選「讓他感覺到我」。Holt 會讀手錶寫進「健康」App 的心率、心率變異、睡眠、活動、血氧和呼吸速率，那一頁右上角可以分項開關。之後角色會感覺到你的狀態，也可能主動碰一下你的脈搏，畫面上會有提示。只在日常單聊生效；通話只帶簡單的一句，RP 和群聊都不帶。20 分鐘內有量到心率時，首頁的心電線會跟著你的心跳走。數據不進備份；角色感覺到的內容會隨那則訊息送到你選的模型來源。這些不能當醫療判斷。',
        zhCN:
            'iPhone 限定。在“我的”点名字下面那行身体小字，选“让他感觉到我”。Holt 会读手表写进“健康”App 的心率、心率变异、睡眠、活动、血氧和呼吸速率，那一页右上角可以分项开关。之后角色会感觉到你的状态，也可能主动碰一下你的脉搏，画面上会有提示。只在日常单聊生效；通话只带简单的一句，RP 和群聊都不带。20 分钟内有量到心率时，首页的心电线会跟着你的心跳走。数据不进备份；角色感觉到的内容会随那则消息送到你选的模型来源。这些不能当医疗判断。',
      ),
      question: L.pick(
        en: 'How can a character sense my heartbeat and sleep?',
        zhTW:
            '怎麼讓角色感覺到我的心跳和睡眠？',
        zhCN:
            '怎么让角色感觉到我的心跳和睡眠？',
      ),
    ),
    GuideManualSection(
      id: 'daily_sense',
      title: L.pick(
        en: 'Weather, time and reminders',
        zhTW:
            '天氣、時間與提醒事項',
        zhCN:
            '天气、时间与提醒事项',
      ),
      keywords: L
          .pick(
            en: 'weather,reminder,calendar event,solar term,time,how long,nagging,keeps asking',
            zhTW: '天氣,提醒事項,行事曆,節氣,時間,多久沒見,好久不見,不催你,一直催,一直問',
            zhCN: '天气,提醒事项,日历,节气,时间,多久没见,好久不见,不催你,一直催,一直问',
          )
          .split(','),
      body: L.pick(
        en: 'Weather sense is under Sensing you in the sidebar, on iPhone and Android; it asks for your approximate location the first time. The character only receives how the weather feels, never a place name or coordinates. On iPhone, Interactions → On your phone lets the character add Reminders and calendar events. In Daily one-to-one chat the character also knows when you have not talked for two or more days, and which days a solar term begins. When you return to an old window on a later day, the date appears above your first message. No nagging, in the window panel at the upper right, is on by default: the character knows when each of your messages was sent and has a sense of how long things take, but still reminds you when you ask.',
        zhTW:
            '天氣感知在側邊欄的「感知到你」，iPhone 和 Android 都有，第一次讀天氣時會要大概位置的權限。角色只會收到體感天氣，不含地名或座標。iPhone 也可以在「互動」的「用到手機的」打開「寫入提醒事項與行事曆」，讓角色幫你記。日常單聊裡，隔了兩天以上沒說話，角色會知道；交節氣那天也知道。隔天回到舊窗口時，你發的第一則訊息上方會標出日期和時間。聊天右上角窗口面板裡的「不催你」預設開著：角色知道你每句話是幾點說的，對你在忙的事心裡有數，不會一直催；你請 TA 提醒的照樣提醒。',
        zhCN:
            '天气感知在侧边栏的“感知到你”，iPhone 和 Android 都有，第一次读天气时会要大概位置的权限。角色只会收到体感天气，不含地名或坐标。iPhone 也可以在“互动”的“用到手机的”打开“写入提醒事项与日历”，让角色帮你记。日常单聊里，隔了两天以上没说话，角色会知道；交节气那天也知道。隔天回到旧窗口时，你发的第一条消息上方会标出日期和时间。聊天右上角窗口面板里的“不催你”默认开着：角色知道你每句话是几点说的，对你在忙的事心里有数，不会一直催；你请 TA 提醒的照样提醒。',
      ),
      question: L.pick(
        en: 'Can characters set reminders or know the weather?',
        zhTW:
            '角色能幫我記提醒、知道天氣嗎？',
        zhCN:
            '角色能帮我记提醒、知道天气吗？',
      ),
    ),
    GuideManualSection(
      id: 'mood_journal',
      title: L.pick(
        en: 'Mood calendar and journal',
        zhTW:
            '心情日曆與手帳',
        zhCN:
            '心情日历与手帐',
      ),
      keywords: L
          .pick(
            en: 'mood calendar,journal,stamp,photo,diary,mood word',
            zhTW: '心情日曆,心情字,手帳,印章,印泥,日記,收藏',
            zhCN: '心情日历,心情字,手帐,印章,印泥,日记,收藏',
          )
          .split(','),
      body: L.pick(
        en: 'Open Mood Calendar from My. Each day carries the character\'s mood color as a stamp plus one short mood line, and solar terms are marked. Tap a day to see that day\'s chat, saved quotes and diary, or stamp it yourself. Open the journal to place a photo and a stamp on the page and write back; the journal can use its own font without changing the rest of the app. Show them attaches the page above the chat input so you can send it. Only characters in Daily mode appear here.',
        zhTW:
            '從「我的」打開「心情日曆」。每天會用角色當天的心情色蓋一個章，配一句心情字，交節氣的日子也標在上面。點某一天可以看那天的對話、收藏和 TA 的日記，空白的日子也能自己補蓋。「翻開手帳」後可以貼相片、擺印章、回 TA 一句，手帳有自己的字體，不影響整個 App。「給 TA 看」會把這頁掛到聊天輸入框上方，讓你發過去。這裡只列出日常模式的角色。',
        zhCN:
            '从“我的”打开“心情日历”。每天会用角色当天的心情色盖一个章，配一句心情字，交节气的日子也标在上面。点某一天可以看那天的对话、收藏和 TA 的日记，空白的日子也能自己补盖。“翻开手帐”后可以贴相片、摆印章、回 TA 一句，手帐有自己的字体，不影响整个 App。“给 TA 看”会把这页挂到聊天输入框上方，让你发过去。这里只列出日常模式的角色。',
      ),
      question: L.pick(
        en: 'How do I use the mood calendar and journal?',
        zhTW:
            '心情日曆和手帳怎麼用？',
        zhCN:
            '心情日历和手帐怎么用？',
      ),
    ),
    GuideManualSection(
      id: 'api_usage',
      title: L.pick(en: 'API usage', zhTW: 'API 額度與用量', zhCN: 'API 额度与用量'),
      keywords: L
          .pick(
            en: 'api,key,usage,cost,token,cache,model,provider',
            zhTW: 'API,密鑰,key,額度,用量,費用,token,緩存,快取,模型,來源',
            zhCN: 'API,密钥,key,额度,用量,费用,token,缓存,模型,来源',
          )
          .split(','),
      body: L.pick(
        en: 'Opening a local screen does not use API credit. Sending chat, Guide, summary, memory, worldbook, image or other model requests can consume credit. Holt records requests, tokens and billed amounts when providers return them. Otherwise it estimates cost from public list prices or the prices you set on the usage page, marked with ~. The usage page is under Models in the sidebar and also shows an estimated cache rate; tap a model there to enter your own price. The provider billing page is authoritative. Cache hits may reduce eligible repeated-prefix costs, but changing the cached prefix can interrupt a hit.',
        zhTW:
            '只打開本地頁面不會消耗 API 額度；送出聊天、嚮導、摘要、記憶、世界書、畫圖或其他模型請求才可能產生消耗。Holt 會記錄來源實際回傳的請求、Token 與金額；來源沒有回傳金額時，用公開牌價或你在用量頁填的單價估算，標成「約」。用量頁在側邊欄的「模型」底下，也看得到預估命中率；點模型就能填自己的單價。最終費用仍以 API 供應商帳單為準。快取命中可降低符合條件的重複前綴成本；改動快取前綴則可能中斷命中。',
        zhCN:
            '只打开本地页面不会消耗 API 额度；送出聊天、向导、摘要、记忆、世界书、画图或其他模型请求才可能产生消耗。Holt 会记录来源实际返回的请求、Token 与金额；来源没有返回金额时，用公开牌价或你在用量页填的单价估算，标成「约」。用量页在侧边栏的“模型”底下，也看得到预估命中率；点模型就能填自己的单价。最终费用仍以 API 供应商账单为准。缓存命中可降低符合条件的重复前缀成本；改动缓存前缀则可能中断命中。',
      ),
      question: L.pick(
        en: 'How does API usage work?',
        zhTW: 'API 額度是怎麼消耗的？',
        zhCN: 'API 额度是怎么消耗的？',
      ),
    ),
    GuideManualSection(
      id: 'window_status',
      title: L.pick(
        en: 'Window model and activity',
        zhTW: '窗口模型與活動',
        zhCN: '窗口模型与活动',
      ),
      keywords: L
          .pick(
            en: 'window status,slider icon,model picker,window tokens,summary count,worldbook count,cache hits,window memories',
            zhTW: '窗口狀態,三條拉桿,滑桿圖標,模型選擇,窗口Token,摘要次數,世界書次數,快取命中,已入庫記憶',
            zhCN: '窗口状态,三条拉杆,滑杆图标,模型选择,窗口Token,摘要次数,世界书次数,缓存命中,已入库记忆',
          )
          .split(','),
      body: L.pick(
        en: 'The model row appears briefly when a chat window opens, then collapses into the three-slider icon at the upper right. Tap it to change the model and inspect this window\'s attributed tokens, summary runs, worldbook runs, cache hits and confirmed memories. Tap the memory count to review, edit or move those memories to the dusty box. Cache hits are left out when the provider does not return reliable hit data. Holt does not guess historical token or worldbook activity created before window attribution was available.',
        zhTW:
            '進入對話窗口時，模型列會短暫顯示，之後收進右上角的三條滑桿圖標。點擊可切換模型，並查看歸屬於目前窗口的 Token、摘要觸發次數、世界書整理次數、快取命中與已確認入庫記憶。點擊記憶數量可查看、編輯，或把記憶移入積灰的小盒子。來源沒有可靠回傳快取資料時，快取命中這一項不會出現；在窗口歸屬功能建立以前產生的歷史 Token 與世界書調用不會被猜測補算。',
        zhCN:
            '进入对话窗口时，模型栏会短暂显示，之后收进右上角的三条滑杆图标。点击可切换模型，并查看归属于当前窗口的 Token、摘要触发次数、世界书整理次数、缓存命中与已确认入库记忆。点击记忆数量可查看、编辑，或把记忆移入积灰的小盒子。来源没有可靠返回缓存数据时，缓存命中这一项不会出现；在窗口归属功能建立以前产生的历史 Token 与世界书调用不会被猜测补算。',
      ),
      question: L.pick(
        en: 'What does the three-slider icon in a chat window do?',
        zhTW: '對話窗口右上角的三條滑桿是做什麼的？',
        zhCN: '对话窗口右上角的三条滑杆是做什么的？',
      ),
    ),
    GuideManualSection(
      id: 'chat_gestures',
      title: L.pick(
        en: 'Gestures in a chat',
        zhTW:
            '聊天裡的手勢',
        zhCN:
            '聊天里的手势',
      ),
      keywords: L
          .pick(
            en: 'gesture,swipe,quote,reply,double tap,stamp,emoji,kaomoji,translate,draft,long press,history',
            zhTW: '手勢,右滑,引用,回覆某一句,雙擊,貼貼,Emoji,顏文字,選字,翻譯,草稿,長按,歷史窗口,用了哪個模型',
            zhCN: '手势,右滑,引用,回复某一句,双击,贴贴,Emoji,颜文字,选字,翻译,草稿,长按,历史窗口,用了哪个模型',
          )
          .split(','),
      body: L.pick(
        en: 'In one-to-one chat: double-tap a message to show its time; swipe it right to quote it; long-press a character\'s bubble to pick an emoji or kaomoji and drag it onto the bubble. The character learns about the stamp with your next message, and may stamp yours too. While selecting text you can copy, select all or translate (translation needs iOS 17.4 or later). Tap the three dots under a reply to see which provider and model wrote it. Everywhere: the kaomoji row in the plus panel opens your library, where you can add and sort them, and unsent text is kept for each window. The history button at the upper right of Home lists earlier windows.',
        zhTW:
            '單聊裡：雙擊訊息顯示時間；右滑引用那一句；長按角色的氣泡，挑一個 Emoji 或顏文字拖到想貼的位置，TA 會在你發下一句話時知道，也可能回貼你。選字時可以複製、全選、翻譯（翻譯需要 iOS 17.4 以上）。點回覆下面的三個點，能看這則用了哪個渠道和模型。單聊群聊都有的：加號裡的顏文字列可以打開自己的顏文字庫，新增和排序；沒發出去的字會按窗口留著。首頁右上角的歷史按鈕可以找回之前的窗口。',
        zhCN:
            '单聊里：双击消息显示时间；右滑引用那一句；长按角色的气泡，挑一个 Emoji 或颜文字拖到想贴的位置，TA 会在你发下一句话时知道，也可能回贴你。选字时可以复制、全选、翻译（翻译需要 iOS 17.4 以上）。点回复下面的三个点，能看这条用了哪个渠道和模型。单聊群聊都有的：加号里的颜文字列可以打开自己的颜文字库，新增和排序；没发出去的字会按窗口留着。首页右上角的历史按钮可以找回之前的窗口。',
      ),
      question: L.pick(
        en: 'What gestures work in a chat?',
        zhTW:
            '聊天裡有哪些手勢可以用？',
        zhCN:
            '聊天里有哪些手势可以用？',
      ),
    ),
    GuideManualSection(
      id: 'thinking',
      title: L.pick(
        en: 'Thinking and inner voice',
        zhTW:
            '思考鏈與心聲',
        zhCN:
            '思考链与心声',
      ),
      keywords: L
          .pick(
            en: 'thinking,reasoning,inner monologue,handwritten,reasoning strength',
            zhTW: '思考鏈,Thinking,心聲,手寫,思考強度,內心獨白',
            zhCN: '思考链,Thinking,心声,手写,思考强度,内心独白',
          )
          .split(','),
      body: L.pick(
        en: 'Thinking has three settings. Off hides it. Model shows the model\'s own reasoning. Handwritten has the character write an inner monologue in their own voice, which uses extra output tokens. Set it for everyone under How TA talks in the sidebar, or for the current character in the window panel at the upper right, where the handwritten prompt can also be edited. Reasoning strength is a separate choice (Auto, Low, Medium, High): hiding the thinking does not lower it. Switching to or from Handwritten rebuilds the cache once.',
        zhTW:
            '思考鏈有三種：「關」不顯示；「模型」顯示模型自己的思考；「手寫」讓角色用自己的口吻寫心聲，會多用一些輸出 token。側邊欄的「說話方式」一次改全部角色；聊天右上角的窗口面板只改目前這位，也能在那裡改手寫 prompt。思考強度（自動／低／中／高）是另一個選項，關掉顯示不會降低強度。切進或切出「手寫」會重建一次快取。',
        zhCN:
            '思考链有三种：“关”不显示；“模型”显示模型自己的思考；“手写”让角色用自己的口吻写心声，会多用一些输出 token。侧边栏的“说话方式”一次改全部角色；聊天右上角的窗口面板只改当前这位，也能在那里改手写 prompt。思考强度（自动／低／中／高）是另一个选项，关掉显示不会降低强度。切进或切出“手写”会重建一次缓存。',
      ),
      question: L.pick(
        en: 'How do I see a character\'s inner thoughts?',
        zhTW:
            '怎麼看到角色的心聲？',
        zhCN:
            '怎么看到角色的心声？',
      ),
    ),
    GuideManualSection(
      id: 'voice_call',
      title: L.pick(
        en: 'Voice strips and calls',
        zhTW:
            '語音條與通話',
        zhCN:
            '语音条与通话',
      ),
      keywords: L
          .pick(
            en: 'voice,call,voice strip,tts,transcript,callkit,common words,phone',
            zhTW: '語音條,語音,通話,打電話,來電,朗讀,聲音模型,轉文字,常用詞彙,聽錯名字',
            zhCN: '语音条,语音,通话,打电话,来电,朗读,声音模型,转文字,常用词汇,听错名字',
          )
          .split(','),
      body: L.pick(
        en: 'Set a voice model under Voice in the sidebar first, then turn on Voice strips so characters can reply by voice; tap the text button on a strip to read it. A character can also have their own voice, set on the character card. Calls work in Daily one-to-one chat. During a call you can switch to typing, and what you say can become a memory. If speech recognition keeps mishearing a name or pet name, add it to Common words on the call page; the character\'s own name is already included. On iPhone, native incoming calls can be turned on under Interactions → On your phone.',
        zhTW:
            '先在側邊欄的「聲音」設定聲音模型，再打開「語音條」，角色就能用語音回你；點語音條上的「文」可以轉成文字。想讓某位角色用自己的聲音，在角色人設卡裡設定。通話只在日常單聊能用：通話中可以切成打字，聊到的事也會寫進記憶。語音辨識老是聽錯名字或稱呼，就在通話頁的「常用詞彙」加進去，角色名字會自動算在內。iPhone 可以在「互動」的「用到手機的」打開原生來電畫面。',
        zhCN:
            '先在侧边栏的“声音”设置声音模型，再打开“语音条”，角色就能用语音回你；点语音条上的“文”可以转成文字。想让某位角色用自己的声音，在角色人设卡里设置。通话只在日常单聊能用：通话中可以切成打字，聊到的事也会写进记忆。语音识别老是听错名字或称呼，就在通话页的“常用词汇”加进去，角色名字会自动算在内。iPhone 可以在“互动”的“用到手机的”打开原生来电画面。',
      ),
      question: L.pick(
        en: 'How do voice strips and calls work?',
        zhTW:
            '語音條和通話怎麼用？',
        zhCN:
            '语音条和通话怎么用？',
      ),
    ),
    GuideManualSection(
      id: 'sidebar_settings',
      title: L.pick(
        en: 'Sidebar settings map',
        zhTW: '側邊欄設定導覽',
        zhCN: '侧边栏设置导览',
      ),
      keywords: L
          .pick(
            en: 'sidebar,settings,models,talk,memory,abilities,rp,app,summary,context strategy,feature switches,usage,swipe',
            zhTW:
                '側邊欄,設定,模型,交流與記憶,會做的事,互動,預設,上下文策略,摘要模型,功能開關,功能模組,花費,用量,左側滑動,入口在哪',
            zhCN:
                '侧边栏,设置,模型,交流与记忆,会做的事,互动,预设,上下文策略,摘要模型,功能开关,功能模块,花费,用量,左侧滑动,入口在哪',
          )
          .split(','),
      body: L.pick(
        en: 'On Home or My, swipe right from the far-left edge to open the sidebar; swipe left or tap the uncovered area to close it. The sidebar has five headings. Short items (Context strategy, Summary, Written for you, Sensing you, Alerts) unfold right in the sidebar; the others open their own page. Models: Chat model (source, API key, favorite models), Usage. Talk & memory: How TA talks (reply style, thinking, emotion coordinates), Context strategy (standard, prefer cache or limit content), Memory (memory mode, vector recall model, timeline, self-notes), Summary (summary model and trigger). RP: Details (RP mode, worldbook organizing, RP summary). What TA can do: Interactions (drawing, diary, stickers, web search, shells, and reminders or native calls on iPhone), Written for you (signature, home greeting, email), Sensing you (bio clock, body sense, weather), Voice. App: Presets & switches (one checklist of what TA may use, the built-in Memory only set, and your own presets, which can also apply automatically in RP), Alerts (reply notifications and haptics), Language & font (interface language, font, font library, size), Guide, Storage (with legal). Mood glow is in Theme Studio under Avatars & glow.',
        zhTW:
            '在「首頁」或「我的」從螢幕最左側向右滑即可打開側邊欄；向左滑或點擊右側空白處可收起。側邊欄有五個大標題。項目少的（上下文策略、摘要、寫給你的、感知到你、通知）點一下直接在側邊欄展開，其他的各開一頁。「模型」：聊天模型（來源、API Key、收藏模型）、用量。「交流與記憶」：說話方式（回覆方式、思考鏈、情緒座標）、上下文策略（標準／優先緩存／限制內容量）、記憶（記憶模式、向量召回模型、時間線、偷偷記住你）、摘要（摘要模型與觸發）。「RP」：詳細設定（RP 模式、世界書整理、RP 摘要）。「TA 會做的事」：互動（畫畫、日記、表情、網路搜尋、貝殼，iPhone 上還有提醒事項與原生來電）、寫給你的（個性簽名、首頁問候語、撰寫郵件）、感知到你（生物鐘、身體感知、天氣感知）、聲音。「App 設定」：預設開關（一張清單勾選 TA 能用的功能、內建「只留記憶」、存成自己的預設一鍵套用，也能指定 RP 自動套用）、通知（回覆通知與震動）、語言字體（介面語言、字體、字體庫、大小）、引導、儲存空間（含法律與開源）。心情流光在主題工坊的「頭像與流光」。',
        zhCN:
            '在“首页”或“我的”从屏幕最左侧向右滑即可打开侧边栏；向左滑或点击右侧空白处可收起。侧边栏有五个大标题。项目少的（上下文策略、摘要、写给你的、感知到你、通知）点一下直接在侧边栏展开，其他的各开一页。“模型”：聊天模型（来源、API Key、收藏模型）、用量。“交流与记忆”：说话方式（回复方式、思考链、情绪坐标）、上下文策略（标准／优先缓存／限制内容量）、记忆（记忆模式、向量召回模型、时间线、偷偷记住你）、摘要（摘要模型与触发）。“RP”：详细设置（RP 模式、世界书整理、RP 摘要）。“TA 会做的事”：互动（画画、日记、表情、网络搜索、贝壳，iPhone 上还有提醒事项与原生来电）、写给你的（个性签名、首页问候语、撰写邮件）、感知到你（生物钟、身体感知、天气感知）、声音。“App 设置”：预设开关（一张清单勾选 TA 能用的功能、内建“只留记忆”、存成自己的预设一键套用，也能指定 RP 自动套用）、通知（回复通知与震动）、语言字体（界面语言、字体、字体库、大小）、引导、储存空间（含法律与开源）。心情流光在主题工坊的“头像与流光”。',
      ),
      question: L.pick(
        en: 'Where are the settings in the sidebar?',
        zhTW: '側邊欄裡的設定分別放在哪裡？',
        zhCN: '侧边栏里的设置分别放在哪里？',
      ),
    ),
    GuideManualSection(
      id: 'home_greeting',
      title: L.pick(
        en: 'Model-generated home greeting',
        zhTW: '首頁模型問候語',
        zhCN: '首页模型问候语',
      ),
      keywords: L
          .pick(
            en: 'home greeting,home message,character card message,model output greeting,home marker,tool prompts',
            zhTW: '首頁問候語,首頁留言,角色卡留言,模型輸出問候語,模型問候,工具系統提示詞,開關',
            zhCN: '首页问候语,首页留言,角色卡留言,模型输出问候语,模型问候,工具系统提示词,开关',
          )
          .split(','),
      body: L.pick(
        en: 'Open the left sidebar, then go to Written for you → Model-generated home greeting. This switch independently controls whether the model may write the short greeting shown on the Home character card. It is the same switch as Home greeting in Presets & switches; turning it off stops its instruction and prevents its hidden output marker from being saved or shown.',
        zhTW:
            '從左側邊欄進入「寫給你的」→「模型輸出問候語」。這個開關只控制模型是否能在首頁角色卡留下短問候語，跟「預設開關」清單裡的「首頁問候語」是同一個開關。關閉後，系統不再注入該指令，也不會保存或顯示模型輸出的隱藏問候標記。',
        zhCN:
            '从左侧边栏进入“写给你的”→“模型输出问候语”。这个开关只控制模型是否能在首页角色卡留下短问候语，跟“预设开关”清单里的“首页问候语”是同一个开关。关闭后，系统不再注入该指令，也不会保存或显示模型输出的隐藏问候标记。',
      ),
      question: L.pick(
        en: 'How do I turn off model-generated greetings on Home?',
        zhTW: '怎麼關閉模型寫在首頁的問候語？',
        zhCN: '怎么关闭模型写在首页的问候语？',
      ),
    ),
    GuideManualSection(
      id: 'persona',
      title: L.pick(
        en: 'Brainstorming a character',
        zhTW: '一起研究新人設',
        zhCN: '一起研究新人设',
      ),
      keywords: L
          .pick(
            en: 'persona,character card,brainstorm,roleplay idea,not sure',
            zhTW: '人設,角色卡,劇本,靈感,設定,想法,沒想好,聊聊',
            zhCN: '人设,角色卡,剧本,灵感,设定,想法,没想好,聊聊',
          )
          .split(','),
      body: L.pick(
        en: 'You can brainstorm without an existing card. The Guide may gradually assemble an editable character-card proposal from your conversation. It never creates or overwrites a formal character until you review and confirm the proposal.',
        zhTW:
            '你可以在沒有既有人設卡的情況下先聊想法。嚮導會從對話逐步整理一份可編輯的人設卡提案；在你檢查並確認之前，不會自動建立角色，也不會覆蓋既有角色卡。',
        zhCN:
            '你可以在没有既有人设卡的情况下先聊想法。向导会从对话逐步整理一份可编辑的人设卡提案；在你检查并确认之前，不会自动建立角色，也不会覆盖已有角色卡。',
      ),
      question: L.pick(
        en: "I don't have an idea yet. Can we talk first?",
        zhTW: '我還沒想好，先聊聊',
        zhCN: '我还没想好，先聊聊',
      ),
    ),
    GuideManualSection(
      id: 'api_setup',
      title: L.pick(
        en: 'API sources and models',
        zhTW: 'API 來源與模型',
        zhCN: 'API 来源与模型',
      ),
      keywords: L
          .pick(
            en: 'api setup,provider,model id,favorite model,advanced settings,thinking',
            zhTW: 'API設定,來源,模型ID,收藏模型,金鑰,AIHubMix,Vertex,ZenMux,Sakana',
            zhCN: 'API设置,来源,模型ID,收藏模型,密钥,AIHubMix,Vertex,ZenMux,Sakana',
          )
          .split(','),
      body: L.pick(
        en: 'Choose a provider, save its credentials, then select or enter a model ID. Newer providers include AIHubMix, Vertex AI, ZenMux and Sakana AI. Favorite models keep their provider identity so the same model name can exist under different routes. Summary, vector recall, search and voice models are set in the sidebar next to the feature they serve. API secrets are kept in secure device storage and are deliberately excluded from portable backups.',
        zhTW:
            '先選擇來源並保存憑證，再拉取列表或直接填入模型 ID。新接入的來源有 AIHubMix、Vertex AI、ZenMux 和 Sakana AI。收藏模型會連同來源一起保存，因此相同模型名可存在於不同渠道。摘要、向量召回、搜尋、聲音這些模型，在側邊欄裡跟各自的功能放在一起。API 密鑰存放於裝置安全儲存區，刻意不進入可攜式備份。',
        zhCN:
            '先选择来源并保存凭证，再拉取列表或直接填入模型 ID。新接入的来源有 AIHubMix、Vertex AI、ZenMux 和 Sakana AI。收藏模型会连同来源一起保存，因此相同模型名可存在于不同渠道。摘要、向量召回、搜索、声音这些模型，在侧边栏里跟各自的功能放在一起。API 密钥存放于设备安全存储区，刻意不进入可携式备份。',
      ),
      question: L.pick(
        en: 'How do I configure an API model?',
        zhTW: 'API 模型要怎麼設定？',
        zhCN: 'API 模型要怎么设置？',
      ),
    ),
    GuideManualSection(
      id: 'cache_context',
      title: L.pick(
        en: 'Cache and context limits',
        zhTW: '快取與上下文限制',
        zhCN: '缓存与上下文限制',
      ),
      keywords: L
          .pick(
            en: 'prompt cache,cache hit,context limit,summary trigger,tokens',
            zhTW: '緩存命中,快取命中,上下文限制,專用摘要,摘要觸發,token門檻',
            zhCN: '缓存命中,上下文限制,专用摘要,摘要触发,token门槛',
          )
          .split(','),
      body: L.pick(
        en: 'Use Cache hit when the selected provider route supports prompt caching and the chat repeatedly sends a long, stable prefix. Holt recognizes eligible routes from both provider and model, including supported Claude routes, direct Gemini routes and providers with verified automatic caching; the current-window recommendation is safer than judging by a model name alone. Use Context send limit for Inkling, local models, routes without verifiable cache support, or when you prefer to cap the number of recent messages sent. The two modes are mutually exclusive. Enabling either mode also enables its dedicated summary when a summary model is configured; without one, summary stays off. Changing the model, Thinking state or stable prompt settings may create a new cache prefix, and provider billing remains authoritative.',
        zhTW:
            '當所選來源路由支援提示詞快取，而且對話會反覆送出較長、穩定的前綴時，適合使用「緩存命中」。Holt 會同時依來源與模型判斷，包含受支援的 Claude 路由、Gemini 直連路由與已確認具有自動快取的來源；因此應優先看窗口內對目前模型顯示的建議，不要只憑模型名稱判斷。Inkling、本地模型、無法驗證快取能力的中轉路由，或希望直接限制近期消息發送條數時，適合使用「上下文發送限制」。兩種模式互斥；開啟任一模式時，若已選摘要模型會同步開啟對應專用摘要，沒有摘要模型則維持關閉。切換模型、Thinking 狀態或穩定提示設定可能產生新的快取前綴，實際計費仍以來源帳單為準。',
        zhCN:
            '当所选来源路由支持提示词缓存，而且对话会反复送出较长、稳定的前缀时，适合使用“缓存命中”。Holt 会同时依来源与模型判断，包含受支持的 Claude 路由、Gemini 直连路由与已确认具有自动缓存的来源；因此应优先看窗口内对当前模型显示的建议，不要只凭模型名称判断。Inkling、本地模型、无法验证缓存能力的中转路由，或希望直接限制近期消息发送条数时，适合使用“上下文发送限制”。两种模式互斥；开启任一模式时，若已选摘要模型会同步开启对应专用摘要，没有摘要模型则维持关闭。切换模型、Thinking 状态或稳定提示设置可能产生新的缓存前缀，实际计费仍以来源账单为准。',
      ),
      question: L.pick(
        en: 'Which models should use cache, and when should I use a context limit?',
        zhTW: '哪些模型適合緩存命中？什麼時候改用上下文限制？',
        zhCN: '哪些模型适合缓存命中？什么时候改用上下文限制？',
      ),
    ),
    GuideManualSection(
      id: 'user_identity',
      title: L.pick(
        en: 'Your identities and bindings',
        zhTW: '你的身分與綁定',
        zhCN: '你的身份与绑定',
      ),
      keywords: L
          .pick(
            en: 'my identity,user persona,profile,binding,daily profile,rp profile',
            zhTW: '我的身分,使用者角色,檔案,綁定角色,日常資料,RP資料,代詞,自我介紹',
            zhCN: '我的身份,用户角色,档案,绑定角色,日常资料,RP资料,代词,自我介绍',
          )
          .split(','),
      body: L.pick(
        en: 'User identities are separate from bot character cards. A profile can hold nickname, pronouns and an introduction, with separate Daily/RP file content where configured. The bound character is shared by both modes. A new window freezes the selected identity snapshot so later edits do not silently rewrite older dialogue. Each identity has its own shell wallet.',
        zhTW:
            '使用者身分與對方角色卡是兩套資料。檔案可保存暱稱、稱謂／代詞與自我介紹，並分別保存日常／RP 內容；綁定角色則由兩種模式共用。新窗口會凍結建立當下的身分快照，後續修改不會偷偷改寫舊對話。貝殼錢包也跟著身分走，每個身分各有一個。',
        zhCN:
            '用户身份与对方角色卡是两套资料。档案可保存昵称、称谓／代词与自我介绍，并分别保存日常／RP 内容；绑定角色则由两种模式共用。新窗口会冻结建立当下的身份快照，后续修改不会偷偷改写旧对话。贝壳钱包也跟着身份走，每个身份各有一个。',
      ),
      question: L.pick(
        en: 'How do my identities and character bindings work?',
        zhTW: '我的身分和角色綁定怎麼運作？',
        zhCN: '我的身份和角色绑定怎么运作？',
      ),
    ),
    GuideManualSection(
      id: 'rp_archive',
      title: L.pick(en: 'RP story data', zhTW: 'RP 劇情資料', zhCN: 'RP 剧情资料'),
      keywords: L
          .pick(
            en: 'worldbook,relationships,story state,characters,lore,knowledge boundary',
            zhTW: '世界書,人物關係,劇情狀態,角色人物,世界觀,知情邊界,身分表',
            zhCN: '世界书,人物关系,剧情状态,角色人物,世界观,知情边界,身份表',
          )
          .split(','),
      body: L.pick(
        en: 'In RP, the worldbook stores durable lore and rules; relationships store pair-specific history and reasons for change; story states keep the latest scene, promises, identity use, knowledge boundaries, body state, plot state and important items. These records are scoped to the current story line and can be inspected from RP story-data entries. They support continuity but never replace the original character card.',
        zhTW:
            'RP 中，世界書保存耐久世界觀與規則；人物關係逐對記錄關係歷史及變化原因；劇情狀態保存當前場景、承諾、身分使用、知情邊界、身體狀態、劇情狀態與重要物品。這些資料綁定目前故事線，可從 RP 劇情資料入口查看；它們用來維持連貫，不會覆蓋原始角色卡。',
        zhCN:
            'RP 中，世界书保存耐久世界观与规则；人物关系逐对记录关系历史及变化原因；剧情状态保存当前场景、承诺、身份使用、知情边界、身体状态、剧情状态与重要物品。这些资料绑定当前故事线，可从 RP 剧情资料入口查看；它们用来维持连贯，不会覆盖原始角色卡。',
      ),
      question: L.pick(
        en: 'What are the worldbook and relationships for?',
        zhTW: '世界書和人物關係分別做什麼？',
        zhCN: '世界书和人物关系分别做什么？',
      ),
    ),
    GuideManualSection(
      id: 'appearance',
      title: L.pick(en: 'Themes and backgrounds', zhTW: '主題與背景', zhCN: '主题与背景'),
      keywords: L
          .pick(
            en: 'theme studio,background,preset,bubble,color,font,bind character,blur',
            zhTW: '主題工坊,背景,預設,氣泡,顏色,字體,綁定角色,模糊度,粒子特效,魚缸,雨絲,開屏,啟動動畫',
            zhCN: '主题工坊,背景,预设,气泡,颜色,字体,绑定角色,模糊度,粒子特效,鱼缸,雨丝,开屏,启动动画',
          )
          .split(','),
      body: L.pick(
        en: 'Theme Studio controls theme colors, bubbles, effects and saved image-background presets. Manual bubble or text choices take priority over automatic colors inferred from a background. Background bindings can select a saved preset for the intended character or story context; unbound content follows the currently selected theme. In a chat with its own background, notices and the input bar take their colors from the picture. Particle effects include ASCII heart, ASCII pulse, red thread chimes and an aquarium whose fish you can feed by tapping, in theme colors or full color; the rain follows the tilt of your phone. Opening, at the bottom of Theme Studio, sets the launch animation: Christmas, New Year, Lunar New Year, the Lantern Festival and each of the 24 solar terms replace it on their day, and any of them can be previewed there. The app font and font library are under Language & font in the sidebar.',
        zhTW:
            '主題工坊管理主題色、氣泡、特效與已保存的圖片背景方案。使用者手動指定的氣泡或文字顏色優先於背景自適應結果。背景綁定可讓指定角色或故事情境使用某套預設；沒有綁定時則沿用目前選中的主題。有自訂背景的聊天，提示和輸入框會跟著圖片取色。粒子特效有字元心臟、字元心電、紅線風鈴，還有點一下就能餵魚的字元魚缸（可選跟主題色或彩色）；雨絲會跟著手機傾斜。主題工坊最下面的「開屏」可以換啟動畫面，聖誕、跨年、除夕、春節、元宵和二十四節氣當天會自動替換，也能先在那裡預覽。全 App 的字體和字體庫在側邊欄的「語言字體」。',
        zhCN:
            '主题工坊管理主题色、气泡、特效与已保存的图片背景方案。用户手动指定的气泡或文字颜色优先于背景自适应结果。背景绑定可让指定角色或故事情境使用某套预设；没有绑定时则沿用目前选中的主题。有自定义背景的聊天，提示和输入框会跟着图片取色。粒子特效有字元心脏、字元心电、红线风铃，还有点一下就能喂鱼的字元鱼缸（可选跟主题色或彩色）；雨丝会跟着手机倾斜。主题工坊最下面的“开屏”可以换启动画面，圣诞、跨年、除夕、春节、元宵和二十四节气当天会自动替换，也能先在那里预览。全 App 的字体和字体库在侧边栏的“语言字体”。',
      ),
      question: L.pick(
        en: 'How do background presets and bindings work?',
        zhTW: '背景方案和綁定怎麼使用？',
        zhCN: '背景方案和绑定怎么使用？',
      ),
    ),
    GuideManualSection(
      id: 'model_browser',
      title: L.pick(
        en: 'Web search and the browser',
        zhTW:
            '上網搜尋與瀏覽器',
        zhCN:
            '上网搜索与浏览器',
      ),
      keywords: L
          .pick(
            en: 'web search,browser,open link,website',
            zhTW: '網路搜尋,上網,瀏覽器,網址,連結,網頁',
            zhCN: '网络搜索,上网,浏览器,网址,链接,网页',
          )
          .split(','),
      body: L.pick(
        en: 'Turn on Web search under Interactions in the sidebar. The character can then look things up, or open a page in a browser you can see. Before opening a site, Holt shows the address and asks you first. Sending a public https link has the same effect: once you agree, the character reads that page. The browser is private and temporary, and each reply can take at most five steps in it.',
        zhTW:
            '在側邊欄的「互動」打開網路搜尋，角色就能查資料，或在你看得到的瀏覽器裡開網頁。打開網站前，Holt 會先顯示網址問你。直接發一個公開的 https 網址也可以，你同意後角色就會去讀那一頁。瀏覽器是無痕的、用完就清，每次回覆最多操作五步。',
        zhCN:
            '在侧边栏的“互动”打开网络搜索，角色就能查资料，或在你看得到的浏览器里开网页。打开网站前，Holt 会先显示网址问你。直接发一个公开的 https 网址也可以，你同意后角色就会去读那一页。浏览器是无痕的、用完就清，每次回复最多操作五步。',
      ),
      question: L.pick(
        en: 'Can a character open a web page?',
        zhTW:
            '角色可以上網看網頁嗎？',
        zhCN:
            '角色可以上网看网页吗？',
      ),
    ),
    GuideManualSection(
      id: 'errors',
      title: L.pick(en: 'Errors and diagnostics', zhTW: '錯誤與診斷', zhCN: '错误与诊断'),
      keywords: L
          .pick(
            en: 'error,diagnostic card,401,403,429,quota,retry,raw log,feedback,contact,email,report',
            zhTW: '報錯,錯誤卡,診斷卡,401,403,429,額度,重試,原始日誌,回饋,回報,聯繫,郵件',
            zhCN: '报错,错误卡,诊断卡,401,403,429,额度,重试,原始日志,反馈,回报,联系,邮件',
          )
          .split(','),
      body: L.pick(
        en: 'Request failures appear in place as persistent diagnostic cards rather than temporary blocking notices. The card gives a plain-language conclusion, lets you retry in place and keeps the raw provider log folded for copying. Authentication errors usually point to credentials or route restrictions; 429 may mean rate limiting or exhausted quota; 5xx means an upstream service problem. For feedback or an error report, email wrenmyco@proton.me; the Guide can help draft the report from the latest five privacy-filtered local error records—please review before sending.',
        zhTW:
            '請求失敗會在原本回覆位置留下可持續查看的診斷卡，而不是用遮擋操作的短暫提示。卡片提供人話結論、原地重試與可展開複製的供應商原始日誌。401／403 通常涉及憑證、限額或節點限制；429 可能是請求過頻或額度用盡；5xx 多為上游服務故障。若要提供回饋或回報錯誤，請寄信到 wrenmyco@proton.me；嚮導可根據最近五條已去除私人內容的本機報錯記錄協助起草，寄出前請先檢查。',
        zhCN:
            '请求失败会在原本回复位置留下可持续查看的诊断卡，而不是用遮挡操作的短暂提示。卡片提供易懂结论、原地重试与可展开复制的供应商原始日志。401／403 通常涉及凭证、限额或节点限制；429 可能是请求过频或额度用尽；5xx 多为上游服务故障。若要提供反馈或报告错误，请发送邮件至 wrenmyco@proton.me；向导可根据最近五条已去除私人内容的本机报错记录协助起草，发送前请先检查。',
      ),
      question: L.pick(
        en: 'What should I do when an API request fails?',
        zhTW: 'API 請求失敗時怎麼處理？',
        zhCN: 'API 请求失败时怎么处理？',
      ),
    ),
    GuideManualSection(
      id: 'image_support',
      title: L.pick(
        en: 'Sending images & unsupported models',
        zhTW: '發送圖片與模型支援說明',
        zhCN: '发送图片与模型支持说明',
      ),
      keywords: L
          .pick(
            en: 'image,photo,picture,vision,send image,cannot send,unsupported,deepseek,multimodal',
            zhTW: '圖片,照片,發不出去,發不了圖,傳圖,視覺,不支援圖片,DeepSeek,多模態,刪圖,編輯圖片',
            zhCN: '图片,照片,发不出去,发不了图,传图,视觉,不支持图片,DeepSeek,多模态,删图,编辑图片',
          )
          .split(','),
      body: L.pick(
        en: 'Not all chat models accept image inputs. Text-only models—such as official DeepSeek (deepseek-chat / deepseek-reasoner / R1), text-only Llama/Qwen/Mistral variants, and non-vision custom or local endpoints—cannot receive photos and will reject image messages. Vision-capable models include Gemini (2.0/2.5+), Claude (3.5/3.7/4+), OpenAI GPT-4o/4.1/5, Grok vision, and Qwen-VL. If a message with an image fails to send, long-press the message, tap Edit, tap × on the image thumbnail to remove it, and resend.',
        zhTW:
            '並非所有聊天模型都支援直接發送圖片。常見「不支援圖片輸入（純文字）」的模型包括：DeepSeek 官方（deepseek-chat／deepseek-reasoner／R1）、純文字版開源模型（如純文字 Llama、Qwen、Mistral）以及未啟用視覺能力（Vision）的自訂／本地端點。常見支援傳圖的模型包括：Gemini（2.0／2.5 以上）、Claude（3.5／3.7／4 系列）、OpenAI GPT-4o／4.1／5、Grok 視覺版與 Qwen-VL 等。如果帶圖訊息發不出去卡住了，可以長按該則訊息 → 點「編輯」→ 點圖片右上角「×」把圖片刪掉後再重新發送。',
        zhCN:
            '并非所有聊天模型都支持直接发送图片。常见「不支持图片输入（纯文本）」的模型包括：DeepSeek 官方（deepseek-chat／deepseek-reasoner／R1）、纯文本版开源模型（如纯文本 Llama、Qwen、Mistral）以及未启用视觉能力（Vision）的自定义／本地端点。常见支持传图的模型包括：Gemini（2.0／2.5 以上）、Claude（3.5／3.7／4 系列）、OpenAI GPT-4o／4.1／5、Grok 视觉版与 Qwen-VL 等。如果带图消息发不出去卡住了，可以长按该条消息 → 点「编辑」→ 点图片右上角「×」把图片删掉后再重新发送。',
      ),
      question: L.pick(
        en: 'Why can’t I send images or photos?',
        zhTW: '為什麼我圖片／照片發不出去？',
        zhCN: '为什么我图片／照片发不出去？',
      ),
    ),
    GuideManualSection(
      id: 'safety_filter',
      title: L.pick(
        en: 'Safety blocks and empty replies',
        zhTW: '安全攔截與回覆被擋',
        zhCN: '安全拦截与回复被挡',
      ),
      keywords: L
          .pick(
            en: 'safety,blocked,filter,prohibited,empty reply,refusal,censored,quarantine',
            zhTW: '安全攔截,被擋,截斷,空白回覆,違禁,敏感詞,拒絕回覆,過濾,自癒,隔離',
            zhCN: '安全拦截,被挡,截断,空白回复,违禁,敏感词,拒绝回复,过滤,自愈,隔离',
          )
          .split(','),
      body: L.pick(
        en: 'When a reply comes back blocked or empty (for example, PROHIBITED_CONTENT or a safety filter), the block comes from the upstream model provider rather than Holt. Holt automatically isolates the blocked turn inside the same window so the rest of your chat can continue cleanly. You can retry in place, long-press to edit or soften the triggering message, or switch to another model or provider route in the upper-right window panel.',
        zhTW:
            '若回覆突然被擋或顯示空白（例如出現 PROHIBITED_CONTENT 或安全過濾提示），這是上游模型供應商端的安全攔截，不是 Holt 限制了你。Holt 會自動在同一個窗口內隔離這次攔截，讓後續對話不被帶壞。你可以先原地重試，或長按編輯稍微改寫上一句再發，也可以點右上角窗口面板切換其他模型或渠道。',
        zhCN:
            '若回复突然被挡或显示空白（例如出现 PROHIBITED_CONTENT 或安全过滤提示），这是上游模型供应商端的安全拦截，不是 Holt 限制了你。Holt 会自动在同一个窗口内隔离这次拦截，让后续对话不被带坏。你可以先原地重试，或长按编辑稍微改写上一句再发，也可以点右上角窗口面板切换其他模型或渠道。',
      ),
      question: L.pick(
        en: 'What should I do if a reply is blocked by a safety filter?',
        zhTW: '回覆遇到安全攔截或空白怎麼辦？',
        zhCN: '回复遇到安全拦截或空白怎么办？',
      ),
    ),
    GuideManualSection(
      id: 'character_card_io',
      title: L.pick(
        en: 'Importing and exporting character cards',
        zhTW: '角色卡匯入與匯出',
        zhCN: '角色卡导入与导出',
      ),
      keywords: L
          .pick(
            en: 'import card,export card,character card,png,json,tavern,sillytavern,share character',
            zhTW: '匯入角色卡,匯出角色卡,角色卡,PNG,JSON,酒館,Tavern,分享角色',
            zhCN: '导入角色卡,导出角色卡,角色卡,PNG,JSON,酒馆,Tavern,分享角色',
          )
          .split(','),
      body: L.pick(
        en: 'Holt supports standard Character Card V2 PNG (with embedded chara data) and JSON character cards. Open the Characters page to import an existing card file, or open a character card to export it as a shareable V2 PNG image. Imported cards keep their name, description and avatar; you can freely edit any field afterward.',
        zhTW:
            'Holt 支援標準 Character Card V2 PNG（內嵌 chara 資料）與 JSON 角色卡。在「角色」頁即可匯入既有的角色卡檔案；點開角色人設卡也能將角色匯出成可分享的標準 V2 PNG 圖片。匯入後會保留名稱、設定與頭像，隨時可以自由微調。',
        zhCN:
            'Holt 支持标准 Character Card V2 PNG（内嵌 chara 数据）与 JSON 角色卡。在“角色”页即可导入已有的角色卡文件；点开角色人设卡也能将角色导出成可分享的标准 V2 PNG 图片。导入后会保留名称、设定与头像，随时可以自由微调。',
      ),
      question: L.pick(
        en: 'How do I import or export a character card?',
        zhTW: '角色卡怎麼匯入或匯出？',
        zhCN: '角色卡怎么导入或导出？',
      ),
    ),
    GuideManualSection(
      id: 'background_notifications',
      title: L.pick(
        en: 'Background reply notifications',
        zhTW: '背景回覆通知收不到',
        zhCN: '后台回复通知收不到',
      ),
      keywords: L
          .pick(
            en: 'notification,background,alert,android,battery,not receiving,push',
            zhTW: '通知,背景回覆,後台,收不到通知,省電,電池,權限,Android,推播',
            zhCN: '通知,后台回复,后台,收不到通知,省电,电池,权限,Android,推送',
          )
          .split(','),
      body: L.pick(
        en: 'Reply notifications can be turned on under App → Alerts in the left sidebar. On Android, if notifications do not arrive after switching away from Holt, check system settings to make sure Holt has notification permission and set its battery usage to Unrestricted (disable battery optimization) so the system does not pause background requests.',
        zhTW:
            '回覆完成通知可在左側邊欄「App 設定」→「通知」打開。如果在 Android 上切去別的 App 後收不到通知，請到手機系統設定確認已開啟 Holt 的通知權限，並把 Holt 的電池用量設為「不受限制」（關閉省電最佳化），避免系統把後台請求暫停。',
        zhCN:
            '回复完成通知可在左侧边栏“App 设置”→“通知”打开。如果在 Android 上切去别的 App 后收不到通知，请到手机系统设置确认已开启 Holt 的通知权限，并把 Holt 的电池用量设为“不受限制”（关闭省电优化），避免系统把后台请求暂停。',
      ),
      question: L.pick(
        en: 'Why am I not getting background reply notifications?',
        zhTW: '為什麼切到後台收不到回覆通知？',
        zhCN: '为什么切到后台收不到回复通知？',
      ),
    ),
    GuideManualSection(
      id: 'storage_cleanup',
      title: L.pick(
        en: 'Storage and cleanup',
        zhTW: '儲存空間管理與清理',
        zhCN: '存储空间管理与清理',
      ),
      keywords: L
          .pick(
            en: 'storage,space,cache,cleanup,delete,size,too large,broken image',
            zhTW: '儲存空間,佔用太大,清理,暫存,釋放空間,圖片快取,刪除檔案',
            zhCN: '存储空间,占用太大,清理,缓存,释放空间,图片缓存,删除文件',
          )
          .split(','),
      body: L.pick(
        en: 'Open App → Storage in the left sidebar to see how much space Holt uses across Chat images, Imported media, Backup files, Voice library, Local models and Cache. You can multi-select items to delete; clearing Cache is always safe and never deletes your chats or memories. Before deleting images that are still referenced in chats or backgrounds, Holt warns you first.',
        zhTW:
            '從左側邊欄「App 設定」→「儲存空間」可以看到 Holt 各類檔案的佔用大小（聊天圖片、還原匯入的媒體、備份檔、語音庫、本地模型、暫存），支援分類多選刪除。清理「暫存」完全安全，不會刪掉任何對話與記憶；若勾選到仍在對話或背景中使用的圖片，刪除前系統會先提醒你。',
        zhCN:
            '从左侧边栏“App 设置”→“存储空间”可以看到 Holt 各类文件的占用大小（聊天图片、还原导入的媒体、备份文件、语音库、本地模型、缓存），支持分类多选删除。清理“缓存”完全安全，不会删掉任何对话与记忆；若勾选到仍在对话或背景中使用的图片，删除前系统会先提醒你。',
      ),
      question: L.pick(
        en: 'How do I free up storage space safely?',
        zhTW: 'App 佔用空間太大怎麼安全清理？',
        zhCN: 'App 占用空间太大怎么安全清理？',
      ),
    ),
  ];

  static List<String> get popularQuestions => sections
      .take(6)
      .map((section) => section.question)
      .toList(growable: false);

  static List<GuideManualSection> retrieve(String query, {int limit = 3}) {
    final terms = RecallTextMatcher.relevanceTerms(
      query,
      maxTerms: 64,
      dropCommonCjkTerms: true,
    );
    if (terms.isEmpty) return const <GuideManualSection>[];
    final scored = <({GuideManualSection section, int score})>[];
    for (final section in sections) {
      var score = 0;
      for (final term in terms) {
        final match = RecallTextMatcher.bestKeywordMatch(
          section.searchableText,
          term,
        );
        if (match == null) continue;
        score += match.score;
        // 內文順口提到的不算數；標題、關鍵詞或推薦問題對得上才是在問這一段。
        if (RecallTextMatcher.containsPhrase(section.headText, term)) {
          score += match.score * 2;
        }
      }
      if (score > 0) scored.add((section: section, score: score));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).map((value) => value.section).toList();
  }

  static List<String> followUpsFor(
    List<GuideManualSection> matched, {
    int limit = 3,
    String exclude = '',
    int? seed,
  }) {
    final used = matched.map((section) => section.id).toSet();
    final related = [...matched]..shuffle(Random(seed));
    final remaining =
        sections
            .where((section) => !used.contains(section.id))
            .toList(growable: false)
          ..shuffle(Random(seed == null ? null : seed + 1));
    return <GuideManualSection>[...related, ...remaining]
        .map((section) => section.question)
        .where((question) => question.trim() != exclude.trim())
        .toSet()
        .take(limit)
        .toList(growable: false);
  }

  static String snapshot() => jsonEncode(<String, Object?>{
    'version': GuideSettings.bundledManualVersion,
    'locale': L.locale,
    'sections': sections.map((section) => section.toJson()).toList(),
  });

  static Future<void> ensureSnapshotPersisted() =>
      GuideSettings.refreshBundledManual(snapshot());
}
