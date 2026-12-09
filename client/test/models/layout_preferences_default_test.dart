import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/layout_preferences.dart';
import 'package:tp_markdown/tp_markdown.dart' show ContentDisplayMode;

void main() {
  test('fromJson ignores legacy tool layout keys', () {
    final prefs = LayoutPreferences.fromJson(const {
      'toolPlacement': 'bottom',
      'toolsArrangement': 'stacked',
      'bottomToolsHeight': 300,
      'membersSplit': 0.5,
    });
    expect(prefs.rightToolsWidth, LayoutPreferences.defaultRightToolsWidth);
    expect(prefs.membersVisible, isTrue);
    expect(prefs.fileTreeVisible, isTrue);
  });

  test('sidebarVisible defaults true and round-trips', () {
    expect(const LayoutPreferences().sidebarVisible, isTrue);
    final parsed = LayoutPreferences.fromJson(const {'sidebarVisible': false});
    expect(parsed.sidebarVisible, isFalse);
    expect(parsed.toJson()['sidebarVisible'], isFalse);
  });

  test('gitGraphColumns defaults, round-trips and tolerates junk', () {
    // 默认：无隐藏列 + 各列默认宽。
    const defaults = LayoutPreferences();
    expect(defaults.gitGraphColumns.hiddenColumns, isEmpty);
    expect(
      defaults.gitGraphColumns.dateWidth,
      GitGraphColumnPrefs.defaultDateWidth,
    );

    // round-trip。
    const custom = GitGraphColumnPrefs(
      hiddenColumns: {GitGraphColumnId.date},
      authorWidth: 160,
    );
    final restored = LayoutPreferences.fromJson(
      const LayoutPreferences(gitGraphColumns: custom).toJson(),
    );
    expect(restored.gitGraphColumns, custom);

    // 未知列名 / 缺字段 / 非 map 容错回默认。
    final junk = LayoutPreferences.fromJson(const {
      'gitGraphColumns': {
        'hiddenColumns': ['nonsense', 3],
        'dateWidth': 'x',
      },
    });
    expect(junk.gitGraphColumns.hiddenColumns, isEmpty);
    expect(
      junk.gitGraphColumns.dateWidth,
      GitGraphColumnPrefs.defaultDateWidth,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'gitGraphColumns': 42,
      }).gitGraphColumns.hiddenColumns,
      isEmpty,
    );

    // 过窄列宽被 clamp 到下限。
    expect(
      custom.withWidth(GitGraphColumnId.commit, 10).commitWidth,
      GitGraphColumnPrefs.minColumnWidth,
    );
  });

  test('rightToolsVisible defaults false and round-trips', () {
    expect(const LayoutPreferences().rightToolsVisible, isFalse);
    expect(LayoutPreferences.fromJson(const {}).rightToolsVisible, isFalse);
    final parsed = LayoutPreferences.fromJson(const {
      'rightToolsVisible': true,
    });
    expect(parsed.rightToolsVisible, isTrue);
    expect(parsed.toJson()['rightToolsVisible'], isTrue);
    final restored = LayoutPreferences.fromJson(
      const LayoutPreferences(rightToolsVisible: true).toJson(),
    );
    expect(restored.rightToolsVisible, isTrue);
  });

  test('sessionTabBarVisible defaults false and round-trips', () {
    expect(const LayoutPreferences().sessionTabBarVisible, isFalse);
    expect(LayoutPreferences.fromJson(const {}).sessionTabBarVisible, isFalse);
    final parsed = LayoutPreferences.fromJson(const {
      'sessionTabBarVisible': false,
    });
    expect(parsed.sessionTabBarVisible, isFalse);
    expect(parsed.toJson()['sessionTabBarVisible'], isFalse);
    final restored = LayoutPreferences.fromJson(
      const LayoutPreferences(sessionTabBarVisible: false).toJson(),
    );
    expect(restored.sessionTabBarVisible, isFalse);
  });

  test('searchVisible defaults true and round-trips', () {
    expect(const LayoutPreferences().searchVisible, isTrue);
    expect(LayoutPreferences.fromJson(const {}).searchVisible, isTrue);
    final parsed = LayoutPreferences.fromJson(const {'searchVisible': false});
    expect(parsed.searchVisible, isFalse);
    expect(parsed.toJson()['searchVisible'], isFalse);
    final restored = LayoutPreferences.fromJson(
      const LayoutPreferences(searchVisible: false).toJson(),
    );
    expect(restored.searchVisible, isFalse);
  });

  test('locale defaults to system (empty) and maps dropdown values', () {
    expect(const LayoutPreferences().locale, isEmpty);
    expect(languagePreferenceUiValue(''), 'system');
    expect(languagePreferenceUiValue('en'), 'en');
    expect(languagePreferenceUiValue('zh'), 'zh');
    expect(languagePreferenceUiValue('zh_CN'), 'zh');
    expect(languagePreferenceStoredLocale('system'), isEmpty);
    expect(languagePreferenceStoredLocale('en'), 'en');
    expect(languagePreferenceStoredLocale('zh'), 'zh');
  });

  test('workspace panes keep large sizes and only clamp mins', () {
    final prefs = LayoutPreferences.fromJson(const {
      'sidebarWidth': 900,
      'rightToolsWidth': 800,
      'workspaceTerminalHeight': 700,
    });
    expect(prefs.sidebarWidth, 900);
    expect(prefs.rightToolsWidth, 800);
    expect(prefs.workspaceTerminalHeight, 700);

    final clamped = const LayoutPreferences().copyWith(
      sidebarWidth: 10,
      rightToolsWidth: 10,
      workspaceTerminalHeight: 10,
    );
    expect(clamped.sidebarWidth, LayoutPreferences.minSidebarWidth);
    expect(clamped.rightToolsWidth, LayoutPreferences.minRightToolsWidth);
    expect(
      clamped.workspaceTerminalHeight,
      LayoutPreferences.minWorkspaceTerminalHeight,
    );
  });

  test('uiFontId and monoFontId default to bundled faces', () {
    expect(const LayoutPreferences().uiFontId, 'notoSansSc');
    expect(const LayoutPreferences().monoFontId, 'jetbrainsMono');
  });

  test('fromJson missing font keys → bundled; unknown → bundled', () {
    expect(LayoutPreferences.fromJson(const {}).uiFontId, 'notoSansSc');
    expect(LayoutPreferences.fromJson(const {}).monoFontId, 'jetbrainsMono');
    expect(
      LayoutPreferences.fromJson(const {'uiFontId': 'nope'}).uiFontId,
      'notoSansSc',
    );
    expect(
      LayoutPreferences.fromJson(const {'monoFontId': 'nope'}).monoFontId,
      'jetbrainsMono',
    );
  });

  test('font ids round-trip when known', () {
    final prefs = const LayoutPreferences().copyWith(
      uiFontId: 'notoSansSc',
      monoFontId: 'jetbrainsMono',
    );
    final json = prefs.toJson();
    final parsed = LayoutPreferences.fromJson(json);
    expect(parsed.uiFontId, 'notoSansSc');
    expect(parsed.monoFontId, 'jetbrainsMono');
  });

  test('installed font ids normalize and round-trip', () {
    expect(normalizeUiFontId('installed:Foo'), 'installed:Foo');
    expect(normalizeUiFontId('installed:'), 'notoSansSc');
    final prefs = const LayoutPreferences().copyWith(
      uiFontId: 'installed:NotoSansCJK-Regular',
      monoFontId: 'installed:JetBrainsMonoNL-Regular',
    );
    final parsed = LayoutPreferences.fromJson(prefs.toJson());
    expect(parsed.uiFontId, 'installed:NotoSansCJK-Regular');
    expect(parsed.monoFontId, 'installed:JetBrainsMonoNL-Regular');
  });

  test('homeSidebarWidth defaults, clamps min, keeps large', () {
    expect(
      const LayoutPreferences().homeSidebarWidth,
      LayoutPreferences.defaultHomeSidebarWidth,
    );
    expect(
      LayoutPreferences.fromJson(const {}).homeSidebarWidth,
      LayoutPreferences.defaultHomeSidebarWidth,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'homeSidebarWidth': 'x',
      }).homeSidebarWidth,
      LayoutPreferences.defaultHomeSidebarWidth,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'homeSidebarWidth': 10,
      }).homeSidebarWidth,
      LayoutPreferences.minHomeSidebarWidth,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'homeSidebarWidth': 900,
      }).homeSidebarWidth,
      900,
    );
    final clamped = const LayoutPreferences().copyWith(homeSidebarWidth: 10);
    expect(clamped.homeSidebarWidth, LayoutPreferences.minHomeSidebarWidth);
    final roundTrip = LayoutPreferences.fromJson(
      const LayoutPreferences(homeSidebarWidth: 500).toJson(),
    );
    expect(roundTrip.homeSidebarWidth, 500);
  });

  test('cot expand prefs defaults and round-trip', () {
    expect(const LayoutPreferences().cotExpandReasoningOnOpen, isFalse);
    expect(const LayoutPreferences().cotExpandToolsOnOpen, isFalse);
    expect(const LayoutPreferences().cotExpandLatestOnOpen, isTrue);
    expect(
      LayoutPreferences.fromJson(const {}).cotExpandReasoningOnOpen,
      isFalse,
    );
    expect(LayoutPreferences.fromJson(const {}).cotExpandLatestOnOpen, isTrue);

    final parsed = LayoutPreferences.fromJson(const {
      'cotExpandReasoningOnOpen': true,
      'cotExpandToolsOnOpen': true,
      'cotExpandLatestOnOpen': false,
    });
    expect(parsed.cotExpandReasoningOnOpen, isTrue);
    expect(parsed.cotExpandToolsOnOpen, isTrue);
    expect(parsed.cotExpandLatestOnOpen, isFalse);
    expect(parsed.toJson()['cotExpandReasoningOnOpen'], isTrue);
    expect(parsed.toJson()['cotExpandToolsOnOpen'], isTrue);
    expect(parsed.toJson()['cotExpandLatestOnOpen'], isFalse);
  });

  test('floating workspace geometry defaults null and round-trips', () {
    const defaults = LayoutPreferences();
    expect(defaults.floatingPanelLeft, isNull);
    expect(defaults.floatingPanelTop, isNull);
    expect(defaults.floatingPanelWidth, isNull);
    expect(defaults.floatingPanelHeight, isNull);
    expect(defaults.floatingToggleDx, isNull);
    expect(defaults.floatingToggleDy, isNull);
    expect(defaults.floatingMaximized, isFalse);

    const prefs = LayoutPreferences(
      floatingPanelLeft: 80,
      floatingPanelTop: 90,
      floatingPanelWidth: 720,
      floatingPanelHeight: 480,
      floatingToggleDx: -24,
      floatingToggleDy: -32,
      floatingMaximized: true,
    );
    final parsed = LayoutPreferences.fromJson(prefs.toJson());
    expect(parsed.floatingPanelLeft, 80);
    expect(parsed.floatingPanelTop, 90);
    expect(parsed.floatingPanelWidth, 720);
    expect(parsed.floatingPanelHeight, 480);
    expect(parsed.floatingToggleDx, -24);
    expect(parsed.floatingToggleDy, -32);
    expect(parsed.floatingMaximized, isTrue);
  });

  test('markdownOpenMode defaults to preview and round-trips', () {
    expect(
      const LayoutPreferences().markdownOpenMode,
      MarkdownOpenMode.preview,
    );
    expect(
      LayoutPreferences.fromJson(const {}).markdownOpenMode,
      MarkdownOpenMode.preview,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'markdownOpenMode': 'source',
      }).markdownOpenMode,
      MarkdownOpenMode.source,
    );
    final remember = const LayoutPreferences().copyWith(
      markdownOpenMode: MarkdownOpenMode.remember,
    );
    expect(
      LayoutPreferences.fromJson(remember.toJson()).markdownOpenMode,
      MarkdownOpenMode.remember,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'markdownOpenMode': 'nope',
      }).markdownOpenMode,
      MarkdownOpenMode.preview,
    );
  });

  test('gitCommitFileOpenMode defaults to tab and round-trips', () {
    expect(
      const LayoutPreferences().gitCommitFileOpenMode,
      GitCommitFileOpenMode.tab,
    );
    expect(
      LayoutPreferences.fromJson(const {}).gitCommitFileOpenMode,
      GitCommitFileOpenMode.tab,
    );
    final inline = const LayoutPreferences().copyWith(
      gitCommitFileOpenMode: GitCommitFileOpenMode.inline,
    );
    expect(
      LayoutPreferences.fromJson(inline.toJson()).gitCommitFileOpenMode,
      GitCommitFileOpenMode.inline,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'gitCommitFileOpenMode': 'nope',
      }).gitCommitFileOpenMode,
      GitCommitFileOpenMode.tab,
    );
  });

  test('content display modes default foldFixedHeight and round-trip', () {
    final defaults = LayoutPreferences.fromJson(const {});
    expect(defaults.chatUserMessageMode, ContentDisplayMode.foldFixedHeight);
    expect(defaults.chatCodeBlockMode, ContentDisplayMode.foldFixedHeight);
    expect(defaults.fileCodeBlockMode, ContentDisplayMode.foldFixedHeight);

    final set = const LayoutPreferences().copyWith(
      chatUserMessageMode: ContentDisplayMode.flatten,
      chatCodeBlockMode: ContentDisplayMode.foldExpandFull,
      fileCodeBlockMode: ContentDisplayMode.flatten,
    );
    final round = LayoutPreferences.fromJson(set.toJson());
    expect(round.chatUserMessageMode, ContentDisplayMode.flatten);
    expect(round.chatCodeBlockMode, ContentDisplayMode.foldExpandFull);
    expect(round.fileCodeBlockMode, ContentDisplayMode.flatten);

    expect(
      LayoutPreferences.fromJson(const {
        'chatUserMessageMode': 'nope',
      }).chatUserMessageMode,
      ContentDisplayMode.foldFixedHeight,
    );
  });

  test('foldToolCallCategories defaults to workhorse + task set', () {
    final prefs = const LayoutPreferences();
    expect(
      prefs.foldToolCallCategories,
      LayoutPreferences.defaultFoldToolCallCategories,
    );
    expect(
      prefs.foldToolCallCategories.contains(AiToolCallCategory.read),
      isTrue,
    );
    expect(
      prefs.foldToolCallCategories.contains(AiToolCallCategory.other),
      isTrue,
    );
    expect(
      prefs.foldToolCallCategories.contains(AiToolCallCategory.task),
      isTrue,
    );
    for (final visible in [
      AiToolCallCategory.subagent,
      AiToolCallCategory.askUser,
      AiToolCallCategory.plan,
    ]) {
      expect(prefs.foldToolCallCategories.contains(visible), isFalse);
    }
  });

  test('foldToolCallCategories round-trips via JSON names', () {
    final prefs = const LayoutPreferences().copyWith(
      foldToolCallCategories: {
        AiToolCallCategory.command,
        AiToolCallCategory.mcp,
      },
    );
    final parsed = LayoutPreferences.fromJson(prefs.toJson());
    expect(parsed.foldToolCallCategories, {
      AiToolCallCategory.command,
      AiToolCallCategory.mcp,
    });
  });

  test('foldToolCallCategories missing key → default; empty list → empty', () {
    expect(
      LayoutPreferences.fromJson(const {}).foldToolCallCategories,
      LayoutPreferences.defaultFoldToolCallCategories,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'foldToolCallCategories': <String>[],
      }).foldToolCallCategories,
      isEmpty,
    );
  });

  test('legacy factory fold set migrates to the current default', () {
    final names = LayoutPreferences.legacyFactoryFoldToolCallCategories
        .map((c) => c.name)
        .toList();
    expect(
      LayoutPreferences.fromJson({
        'foldToolCallCategories': names,
      }).foldToolCallCategories,
      LayoutPreferences.defaultFoldToolCallCategories,
    );
    expect(
      LayoutPreferences.fromJson({
        'foldToolCallCategories': [...names, 'subagent'],
      }).foldToolCallCategories.contains(AiToolCallCategory.task),
      isTrue,
    );
  });

  test('legacy visible-task fold set migrates task into the default', () {
    final names = LayoutPreferences.legacyVisibleTaskFoldToolCallCategories
        .map((c) => c.name)
        .toList();
    final migrated = LayoutPreferences.fromJson({
      'foldToolCallCategories': names,
    }).foldToolCallCategories;
    expect(migrated, LayoutPreferences.defaultFoldToolCallCategories);
    expect(migrated.contains(AiToolCallCategory.task), isTrue);

    // A set with an extra category is a real customization: leave it alone.
    final customized = LayoutPreferences.fromJson({
      'foldToolCallCategories': [...names, 'subagent'],
    }).foldToolCallCategories;
    expect(customized.contains(AiToolCallCategory.task), isFalse);
  });

  test('legacy workhorse fold set migrates other into the default', () {
    final names = LayoutPreferences.legacyWorkhorseFoldToolCallCategories
        .map((c) => c.name)
        .toList();
    expect(
      LayoutPreferences.fromJson({
        'foldToolCallCategories': names,
      }).foldToolCallCategories,
      LayoutPreferences.defaultFoldToolCallCategories,
    );
  });

  test('gitGraphDetailWidth defaults, round-trips and clamps min', () {
    expect(
      const LayoutPreferences().gitGraphDetailWidth,
      LayoutPreferences.defaultGitGraphDetailWidth,
    );
    expect(
      LayoutPreferences.fromJson(const {}).gitGraphDetailWidth,
      LayoutPreferences.defaultGitGraphDetailWidth,
    );
    // junk / 缺字段容错回默认。
    expect(
      LayoutPreferences.fromJson(const {
        'gitGraphDetailWidth': 'x',
      }).gitGraphDetailWidth,
      LayoutPreferences.defaultGitGraphDetailWidth,
    );
    // 过窄 clamp 到下限；超大值保留（父布局再 clamp显示）。
    expect(
      LayoutPreferences.fromJson(const {
        'gitGraphDetailWidth': 10,
      }).gitGraphDetailWidth,
      LayoutPreferences.minGitGraphDetailWidth,
    );
    expect(
      LayoutPreferences.fromJson(const {
        'gitGraphDetailWidth': 900,
      }).gitGraphDetailWidth,
      900,
    );
    final roundTrip = LayoutPreferences.fromJson(
      const LayoutPreferences(gitGraphDetailWidth: 500).toJson(),
    );
    expect(roundTrip.gitGraphDetailWidth, 500);
    final clamped = const LayoutPreferences().copyWith(gitGraphDetailWidth: 10);
    expect(
      clamped.gitGraphDetailWidth,
      LayoutPreferences.minGitGraphDetailWidth,
    );
  });

  test('gitGraphHeaderVisible defaults true and round-trips', () {
    expect(LayoutPreferences.fromJson(const {}).gitGraphHeaderVisible, isTrue);
    final parsed = LayoutPreferences.fromJson(const {
      'gitGraphHeaderVisible': false,
    });
    expect(parsed.gitGraphHeaderVisible, isFalse);
    final restored = LayoutPreferences.fromJson(parsed.toJson());
    expect(restored.gitGraphHeaderVisible, isFalse);
  });

  test('autoOpenSubagentPreview defaults false and round-trips', () {
    expect(const LayoutPreferences().autoOpenSubagentPreview, isFalse);
    expect(
      LayoutPreferences.fromJson(const {}).autoOpenSubagentPreview,
      isFalse,
    );
    final parsed = LayoutPreferences.fromJson(const {
      'autoOpenSubagentPreview': true,
    });
    expect(parsed.autoOpenSubagentPreview, isTrue);
    expect(parsed.toJson()['autoOpenSubagentPreview'], isTrue);
    final restored = LayoutPreferences.fromJson(
      const LayoutPreferences(autoOpenSubagentPreview: true).toJson(),
    );
    expect(restored.autoOpenSubagentPreview, isTrue);
  });

  test('floatingPreviewTabs defaults to true and round-trips', () {
    expect(const LayoutPreferences().floatingPreviewTabs, isTrue);
    final off = const LayoutPreferences().copyWith(floatingPreviewTabs: false);
    expect(off.toJson()['floatingPreviewTabs'], false);
    expect(
      LayoutPreferences.fromJson(off.toJson()).floatingPreviewTabs,
      isFalse,
    );
  });

  test('fromJson tolerates missing floatingPreviewTabs', () {
    expect(LayoutPreferences.fromJson(const {}).floatingPreviewTabs, isTrue);
  });

  test('treeIndentGuidesVisible defaults to true and round-trips', () {
    expect(const LayoutPreferences().treeIndentGuidesVisible, isTrue);
    expect(
      LayoutPreferences.fromJson(const {}).treeIndentGuidesVisible,
      isTrue,
    );
    final off = const LayoutPreferences().copyWith(
      treeIndentGuidesVisible: false,
    );
    expect(off.toJson()['treeIndentGuidesVisible'], isFalse);
    expect(
      LayoutPreferences.fromJson(off.toJson()).treeIndentGuidesVisible,
      isFalse,
    );
  });

  test('right-tool open set defaults empty and round-trips', () {
    expect(const LayoutPreferences().rightToolOpenIds, isEmpty);
    expect(const LayoutPreferences().rightToolSelectedId, isNull);
    expect(const LayoutPreferences().rightToolDismissedIds, isEmpty);
    expect(LayoutPreferences.fromJson(const {}).rightToolOpenIds, isEmpty);

    final parsed = LayoutPreferences.fromJson(const {
      'rightToolOpenIds': ['members', 'nope', 'mailbox', 'members'],
      'rightToolSelectedId': 'mailbox',
      'rightToolDismissedIds': ['board', 'bogus'],
    });
    expect(parsed.rightToolOpenIds, ['members', 'mailbox']);
    expect(parsed.rightToolSelectedId, 'mailbox');
    expect(parsed.rightToolDismissedIds, ['board']);

    final restored = LayoutPreferences.fromJson(parsed.toJson());
    expect(restored.rightToolOpenIds, ['members', 'mailbox']);
    expect(restored.rightToolSelectedId, 'mailbox');
    expect(restored.rightToolDismissedIds, ['board']);
  });

  test('rightToolSelectedId unknown values become null', () {
    expect(
      LayoutPreferences.fromJson(const {
        'rightToolSelectedId': 'nope',
      }).rightToolSelectedId,
      isNull,
    );
  });

  test('copyWith can clear rightToolSelectedId', () {
    const prefs = LayoutPreferences(
      rightToolOpenIds: ['members'],
      rightToolSelectedId: 'members',
    );
    final cleared = prefs.copyWith(clearRightToolSelectedId: true);
    expect(cleared.rightToolSelectedId, isNull);
    expect(cleared.rightToolOpenIds, ['members']);
  });

  test('restoreTerminalSessions defaults false and round-trips', () {
    expect(const LayoutPreferences().restoreTerminalSessions, isFalse);
    expect(
      LayoutPreferences.fromJson(const {}).restoreTerminalSessions,
      isFalse,
    );
    const enabled = LayoutPreferences(restoreTerminalSessions: true);
    expect(enabled.toJson()['restoreTerminalSessions'], isTrue);
    expect(
      LayoutPreferences.fromJson(enabled.toJson()).restoreTerminalSessions,
      isTrue,
    );
    expect(
      enabled.copyWith(restoreTerminalSessions: false).restoreTerminalSessions,
      isFalse,
    );
  });
}
