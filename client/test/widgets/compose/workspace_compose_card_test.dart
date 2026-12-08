import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_text_controller.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_token_document.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/pages/chat/session_model_menu.dart';
import 'package:teampilot/pages/chat/session_mode_menu.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_clip.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_file_drop_ingestor.dart';
import 'package:teampilot/widgets/compose/compose_at_file_chip_row.dart';
import 'package:teampilot/widgets/compose/compose_paste_clip_bar.dart';
import 'package:teampilot/widgets/compose/compose_chrome.dart';
import 'package:teampilot/widgets/compose/compose_file_drop_region.dart';
import 'package:teampilot/widgets/compose/compose_menu_chip.dart';
import 'package:teampilot/widgets/compose/compose_permission_chip.dart';
import 'package:teampilot/widgets/compose/compose_trigger_field.dart';
import 'package:teampilot/widgets/compose/workspace_compose_card.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

/// The single "+" add menu; attach, effort, window and security live inside it.
ComposeMenuIconChip _addMenuChip(WidgetTester tester) {
  return tester.widget<ComposeMenuIconChip>(
    find.ancestor(
      of: find.byIcon(Icons.add),
      matching: find.byType(ComposeMenuIconChip),
    ),
  );
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  Widget pumpCard({
    required ComposeChrome chrome,
    bool deferFieldMount = false,
    ComposeTextController? controller,
    FocusNode? focusNode,
    ValueChanged<String>? onOpenAtFile,
    ComposeClip? clip,
    bool canSubmit = false,
    bool isSubmitting = false,
    VoidCallback? onSubmit,
    VoidCallback? onAttach,
  }) {
    final resolvedController = controller ?? ComposeTextController();
    if (controller == null) addTearDown(resolvedController.dispose);
    final resolvedFocusNode = focusNode ?? FocusNode();
    if (focusNode == null) addTearDown(resolvedFocusNode.dispose);
    final dropTarget = ComposeFileDropIngestor(
      workspaceRoot: '/tmp',
      onInsertReferences: (_) {},
      usesPosixPaths: false,
    );

    return MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: Scaffold(
        body: WorkspaceComposeCard(
          controller: resolvedController,
          focusNode: resolvedFocusNode,
          hint: 'Ask anything',
          canSubmit: canSubmit,
          onSubmit: onSubmit ?? () {},
          onChanged: (_) {},
          chrome: chrome,
          dropTarget: dropTarget,
          attachTooltip: 'Attach',
          voiceTooltip: 'Voice',
          voiceCancelTooltip: 'Cancel',
          voiceStopTooltip: 'Stop',
          isVoiceListening: false,
          voiceElapsed: Duration.zero,
          voiceSoundLevel: 0,
          onAttach: onAttach ?? () {},
          onVoice: () {},
          onVoiceCancel: () {},
          onVoiceStop: () {},
          workspaceRoot: '/tmp',
          skills: const [],
          plugins: const [],
          slashBundle: const ConfigBundle(),
          deferFieldMount: deferFieldMount,
          onOpenAtFile: onOpenAtFile,
          clip: clip,
          isSubmitting: isSubmitting,
        ),
      ),
    );
  }

  const unboundChrome = UnboundComposeChrome(
    autoChipLabel: 'Preset',
    autoChipSpecs: <Never>[],
    onAutoChipSelected: _noop,
  );

  const boundChrome = BoundComposeChrome(
    identityLabel: 'Team',
    identityIcon: Icons.groups_outlined,
    modelPresetLabel: 'Model',
    modelCascadeSpecs: [
      TpActionMenuSpec.item(
        value: 'preset-x',
        icon: Icons.terminal_outlined,
        label: 'X',
      ),
    ],
    onModelCascadeSelected: _noopObject,
  );

  testWidgets(
    'unbound compose without permission control keeps ordinary chips',
    (tester) async {
      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: pumpCard(
            chrome: const UnboundComposeChrome(
              autoChipLabel: 'Preset',
              autoChipSpecs: <Never>[],
              onAutoChipSelected: _noop,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ComposePermissionChip), findsNothing);
      expect(find.text('Preset'), findsOneWidget);
      expect(find.text('Simple'), findsNothing);
      expect(find.byIcon(Icons.add), findsOneWidget);
    },
  );

  testWidgets('bound compose without permission control keeps model chip', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: boundChrome),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ComposePermissionChip), findsNothing);
    expect(find.text('Team'), findsOneWidget);
    expect(find.text('Model'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
  });

  testWidgets('bound compose merges ACP agent models with launch config', (
    tester,
  ) async {
    Object? selected;
    final specs = buildSessionModelMenuSpecs(
      launchSpecs: const [
        TpActionMenuSpec.item(value: 'preset-x', label: 'Launch X'),
      ],
      modelState: const AcpModelState(
        configId: 'model',
        currentId: 'sonnet',
        options: [
          AcpModelOption(id: 'sonnet', name: 'Sonnet'),
          AcpModelOption(id: 'opus', name: 'Opus'),
        ],
      ),
      agentSectionLabel: 'Agent model',
      launchSectionLabel: 'Launch config',
    );
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: BoundComposeChrome(
            modelPresetLabel: 'Sonnet',
            modelCascadeSpecs: specs,
            onModelCascadeSelected: (value) => selected = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sonnet'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.terminal_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Agent model'), findsOneWidget);
    await tester.tap(find.text('Opus'));
    await tester.pumpAndSettle();
    expect(selected, const AcpModelPick('opus'));
  });

  testWidgets('bound compose renders the ACP mode row in the add menu', (
    tester,
  ) async {
    Object? selected;
    final specs = buildSessionModeMenuSpecs(
      modeState: const AcpModeState(
        currentId: 'plan',
        options: [
          AcpModeOption(id: 'default', name: 'Default'),
          AcpModeOption(id: 'plan', name: 'Plan', description: 'Read-only'),
        ],
      ),
    );
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: BoundComposeChrome(
            moreOptions: ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(label: 'Mode', children: specs),
              ],
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = _addMenuChip(tester);
    final mode = chip.specs.where((spec) => spec.label == 'Mode').single;
    expect(
      mode.children!.map((spec) => spec.label),
      containsAll(['Default', 'Plan']),
    );
    chip.onSelected(const AcpModePick('default'));
    expect(selected, const AcpModePick('default'));
  });

  testWidgets('explicit permission control remains reusable in bound compose', (
    tester,
  ) async {
    LaunchSecurityPolicy? selected;
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: BoundComposeChrome(
            permissionControl: ComposePermissionControl(
              supportedPolicies: Set.unmodifiable({
                LaunchSecurityPolicy.cliDefault,
                LaunchSecurityPolicy.fullAccess,
              }),
              launchSecurityPolicy: LaunchSecurityPolicy.cliDefault,
              defaultLabel: 'Default permissions',
              fullAccessLabel: 'Full access',
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = _addMenuChip(tester);
    final security = chip.specs
        .where((spec) => spec.label == 'Security mode')
        .single;
    expect(
      security.children!.map((spec) => spec.label),
      containsAll(['Default permissions', 'Full access']),
    );
    chip.onSelected(LaunchSecurityPolicy.fullAccess);
    expect(selected, LaunchSecurityPolicy.fullAccess);
  });

  testWidgets('ACP Ask permission control shows chip on unbound compose', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: UnboundComposeChrome(
            autoChipLabel: 'Preset',
            autoChipSpecs: const [],
            onAutoChipSelected: _noop,
            permissionControl: ComposePermissionControl(
              supportedPolicies: Set.unmodifiable({
                LaunchSecurityPolicy.ask,
                LaunchSecurityPolicy.fullAccess,
              }),
              launchSecurityPolicy: LaunchSecurityPolicy.ask,
              defaultLabel: 'Ask',
              fullAccessLabel: 'Full access',
              askLabel: 'Ask',
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final security = _addMenuChip(
      tester,
    ).specs.where((spec) => spec.label == 'Security mode').single;
    expect(security.children!.map((spec) => spec.label), contains('Ask'));
  });

  testWidgets('ACP Ask permission control shows chip on bound compose', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: BoundComposeChrome(
            identityLabel: 'Team',
            identityIcon: Icons.groups_outlined,
            permissionControl: ComposePermissionControl(
              supportedPolicies: Set.unmodifiable({
                LaunchSecurityPolicy.ask,
                LaunchSecurityPolicy.fullAccess,
              }),
              launchSecurityPolicy: LaunchSecurityPolicy.fullAccess,
              defaultLabel: 'Ask',
              fullAccessLabel: 'Full access',
              askLabel: 'Ask',
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final security = _addMenuChip(
      tester,
    ).specs.where((spec) => spec.label == 'Security mode').single;
    expect(
      security.children!.map((spec) => spec.label),
      contains('Full access'),
    );
  });

  testWidgets(
    'add menu starts with attach and separates groups with dividers',
    (tester) async {
      var attached = 0;
      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: pumpCard(
            onAttach: () => attached++,
            chrome: BoundComposeChrome(
              moreOptions: ComposeMoreOptions(
                menus: [
                  TpActionMenuSpec.submenu(label: 'Expert', children: []),
                ],
                onSelected: (_) {},
              ),
              permissionControl: ComposePermissionControl(
                supportedPolicies: Set.unmodifiable({
                  LaunchSecurityPolicy.cliDefault,
                }),
                launchSecurityPolicy: LaunchSecurityPolicy.cliDefault,
                defaultLabel: 'Default permissions',
                fullAccessLabel: 'Full access',
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final specs = _addMenuChip(tester).specs;
      expect(specs.first.label, 'Attach');
      expect(specs.first.icon, Icons.attach_file_rounded);
      expect(specs[1].isDivider, isTrue);
      final security = specs
          .where((spec) => spec.label == 'Security mode')
          .single;
      expect(security.icon, Icons.shield_outlined);
      expect(specs[specs.indexOf(security) - 1].isDivider, isTrue);

      _addMenuChip(tester).onSelected(specs.first.value);
      expect(attached, 1);
    },
  );

  testWidgets('security mode continues the menus when the caller groups it', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: BoundComposeChrome(
            moreOptions: ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(label: 'Thinking effort', children: []),
                TpActionMenuSpec.submenu(label: 'Context window', children: []),
              ],
              securityContinuesMenus: true,
              onSelected: (_) {},
            ),
            permissionControl: ComposePermissionControl(
              supportedPolicies: Set.unmodifiable({
                LaunchSecurityPolicy.ask,
                LaunchSecurityPolicy.fullAccess,
              }),
              launchSecurityPolicy: LaunchSecurityPolicy.ask,
              defaultLabel: 'Ask',
              fullAccessLabel: 'Full access',
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final specs = _addMenuChip(tester).specs;
    final security = specs.where((spec) => spec.label == 'Security mode').single;
    expect(specs[specs.indexOf(security) - 1].label, 'Context window');
    expect(specs.last, security);
  });

  testWidgets('trailing menus sit after the security submenu', (tester) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: BoundComposeChrome(
            moreOptions: ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(label: 'Thinking effort', children: []),
              ],
              trailingMenus: [TpActionMenuSpec.item(label: 'Load session options')],
              securityContinuesMenus: true,
              onSelected: (_) {},
            ),
            permissionControl: ComposePermissionControl(
              supportedPolicies: Set.unmodifiable({
                LaunchSecurityPolicy.ask,
                LaunchSecurityPolicy.fullAccess,
              }),
              launchSecurityPolicy: LaunchSecurityPolicy.ask,
              defaultLabel: 'Ask',
              fullAccessLabel: 'Full access',
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final specs = _addMenuChip(tester).specs;
    final security = specs.where((spec) => spec.label == 'Security mode').single;
    expect(specs[specs.indexOf(security) - 1].label, 'Thinking effort');
    expect(specs.last.label, 'Load session options');
    expect(specs[specs.length - 2].isDivider, isTrue);
  });

  testWidgets('add menu folds effort and context window submenus', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: BoundComposeChrome(
            moreOptions: ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(
                  label: 'Thinking effort',
                  children: [
                    TpActionMenuSpec.item(value: 'high', label: 'high'),
                  ],
                ),
                TpActionMenuSpec.submenu(
                  label: 'Context window',
                  children: [
                    TpActionMenuSpec.item(value: '300K', label: '300K'),
                  ],
                ),
              ],
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = _addMenuChip(tester);
    expect(
      chip.specs.map((spec) => spec.label),
      containsAll(['Thinking effort', 'Context window']),
    );
  });

  testWidgets('unbound chrome shows the auto chip and drop region', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Preset'), findsOneWidget);
    expect(find.text('Simple'), findsNothing);
    expect(find.byType(ComposeFileDropRegion), findsOneWidget);
  });

  testWidgets(
    'bound chrome shows identity label and model preset chip, no mode labels',
    (tester) async {
      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: pumpCard(chrome: boundChrome),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Team'), findsOneWidget);
      expect(find.text('Model'), findsOneWidget);
      expect(find.text('Simple'), findsNothing);
    },
  );

  testWidgets('deferFieldMount true wraps field in TpDeferredMountShell', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome, deferFieldMount: true),
      ),
    );

    expect(find.byType(TpDeferredMountShell), findsOneWidget);
    // Tests mount the child immediately (FLUTTER_TEST).
    expect(find.byType(ComposeTriggerField), findsOneWidget);
  });

  testWidgets('deferFieldMount false does not wrap field in deferred shell', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome),
      ),
    );

    expect(find.byType(TpDeferredMountShell), findsNothing);
    expect(find.byType(ComposeTriggerField), findsOneWidget);
  });

  testWidgets('shows at-file chip row when controller has @ refs', (
    tester,
  ) async {
    final controller = ComposeTextController();
    addTearDown(controller.dispose);
    controller.insertToken(
      start: 0,
      end: 0,
      tokenText: '@src/main.dart',
      kind: ComposeTokenKind.fileReference,
      payload: '@src/main.dart',
    );
    final opened = <String>[];

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: unboundChrome,
          controller: controller,
          onOpenAtFile: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ComposeAtFileChipRow), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(ComposeAtFileChipRow),
        matching: find.text('main.dart'),
      ),
    );
    expect(opened.single, '/tmp/src/main.dart');
  });

  testWidgets('bound chrome does not embed launch error inside the card', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: const BoundComposeChrome(
            identityLabel: 'Team',
            launchError: 'Something went wrong',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Launch errors render above the card (compose section slot), not inside.
    expect(find.text("Couldn't start session"), findsNothing);
    expect(find.text('Something went wrong'), findsNothing);
  });

  testWidgets('empty input shows voice in trailing slot; text shows send', (
    tester,
  ) async {
    final controller = ComposeTextController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome, controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.mic_none_outlined), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);

    controller.text = 'hello';
    await tester.pump();

    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.mic_none_outlined), findsNothing);
  });

  testWidgets('submitting with an empty field keeps the send spinner visible', (
    tester,
  ) async {
    final controller = ComposeTextController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: unboundChrome,
          controller: controller,
          isSubmitting: true,
        ),
      ),
    );
    // The progress indicator animates forever — never pumpAndSettle here.
    await tester.pump();

    // The compose field is cleared as soon as the send starts; the trailing
    // slot must keep the send control (spinner), not the idle voice mic.
    expect(find.byIcon(Icons.mic_none_outlined), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
    'launch-ok canSubmit enables send from local text without parent rebuild',
    (tester) async {
      final controller = ComposeTextController();
      addTearDown(controller.dispose);
      var submitted = false;

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: pumpCard(
            chrome: unboundChrome,
            controller: controller,
            canSubmit: true,
            onSubmit: () => submitted = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.text = 'hello';
      await tester.pump();

      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      expect(submitted, isTrue);
    },
  );

  testWidgets('renders paste clip bar only while clip is collapsed', (
    tester,
  ) async {
    final clip = ComposeClip();
    addTearDown(clip.dispose);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome, clip: clip),
      ),
    );
    expect(find.byType(ComposePasteClipBar), findsNothing);

    clip.setPasted('a\nb\nc');
    await tester.pump();
    expect(find.byType(ComposePasteClipBar), findsOneWidget);
    expect(find.textContaining('3 lines'), findsOneWidget);

    clip.clear();
    await tester.pump();
    expect(find.byType(ComposePasteClipBar), findsNothing);
  });

  testWidgets('collapsed block text does not create at-file chips', (
    tester,
  ) async {
    // Pasted text is plain text: only explicitly inserted tokens are refs.
    final clip = ComposeClip();
    addTearDown(clip.dispose);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome, clip: clip),
      ),
    );
    clip.setPasted('see @lib/main.dart inside the block');
    await tester.pump();

    expect(find.byType(ComposeAtFileChipRow), findsNothing);
  });

  testWidgets(
    'real oversized paste collapses into the clip and shows the bar',
    (tester) async {
      final controller = ComposeTextController();
      final clip = ComposeClip();
      addTearDown(controller.dispose);
      addTearDown(clip.dispose);

      await tester.pumpWidget(
        RepositoryProvider<HomeStorage>.value(
          value: testHomeStorage,
          child: pumpCard(
            chrome: unboundChrome,
            controller: controller,
            clip: clip,
          ),
        ),
      );

      final longText = List.generate(30, (i) => 'line $i').join('\n');
      controller.value = TextEditingValue(
        text: longText,
        selection: TextSelection.collapsed(offset: longText.length),
      );
      await tester.pump();

      expect(clip.collapsed, isTrue);
      expect(find.byType(ComposePasteClipBar), findsOneWidget);
    },
  );

  testWidgets('team mode hides the auto chip when its label is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: const UnboundComposeChrome(
            autoChipSpecs: <Never>[],
            onAutoChipSelected: _noop,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Preset'), findsNothing);
  });

  testWidgets('selection tag renders in the toolbar and clears', (
    tester,
  ) async {
    var cleared = 0;
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: UnboundComposeChrome(
            autoChipSpecs: const <Never>[],
            onAutoChipSelected: _noop,
            selectionTag: ComposeSelectionTagSpec(
              icon: Icons.psychology_outlined,
              label: 'Reviewer',
              clearTooltip: 'Cancel',
              onClear: () => cleared++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reviewer'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(cleared, 1);
  });

  testWidgets('add menu sits left of the toolbar chips', (tester) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(chrome: unboundChrome),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getCenter(find.byIcon(Icons.add)).dx,
      lessThan(tester.getCenter(find.text('Preset')).dx),
    );
  });

  testWidgets('add menu exposes expert and team submenus', (tester) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: const UnboundComposeChrome(
            autoChipSpecs: <Never>[],
            onAutoChipSelected: _noop,
            moreOptions: ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(label: 'Expert', children: []),
                TpActionMenuSpec.submenu(label: 'Team', children: []),
              ],
              onSelected: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = _addMenuChip(tester);
    expect(
      chip.specs.map((spec) => spec.label),
      containsAll(['Expert', 'Team']),
    );
  });

  testWidgets('expert tag plus add menu replaces the old mode chips', (
    tester,
  ) async {
    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: pumpCard(
          chrome: UnboundComposeChrome(
            autoChipLabel: 'Preset',
            autoChipSpecs: const <Never>[],
            onAutoChipSelected: _noop,
            moreOptions: const ComposeMoreOptions(
              menus: [
                TpActionMenuSpec.submenu(label: 'Expert', children: []),
                TpActionMenuSpec.submenu(label: 'Team', children: []),
              ],
              onSelected: _noop,
            ),
            selectionTag: const ComposeSelectionTagSpec(
              icon: Icons.psychology_outlined,
              label: 'Reviewer',
              clearTooltip: 'Cancel',
              onClear: _noopVoid,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Simple'), findsNothing);
    expect(find.text('Reviewer'), findsOneWidget);
    expect(_addMenuChip(tester).specs.map((s) => s.label), contains('Expert'));
  });
}

void _noop(Object? _) {}
void _noopObject(Object? _) {}
void _noopVoid() {}
