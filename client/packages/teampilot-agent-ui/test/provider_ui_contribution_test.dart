import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_ui/teampilot_agent_ui.dart';

class _Localization implements ProviderUiLocalization {
  const _Localization();

  @override
  String label(String key) => key;
}

class _Contribution implements ProviderUiContribution {
  _Contribution(this.agentId, {this.flavorId});

  @override
  final AgentId agentId;

  @override
  final String? flavorId;

  @override
  ProviderUiMetadata get metadata => ProviderUiMetadata(title: agentId.value);

  @override
  Widget buildForm(BuildContext context, ProviderFormSectionProps props) =>
      const SizedBox();

  @override
  Widget? buildLoginDialog(BuildContext context, ProviderLoginProps props) =>
      null;
}

void main() {
  const agent = AgentId('claude');
  final provider = ProviderDescriptor(
    agentId: agent,
    id: 'official',
    name: 'Official',
    config: ProviderConfigFields([]),
  );

  test('registry isolates agent and flavor contributions', () {
    final registry = ProviderUiRegistry([
      _Contribution(agent),
      _Contribution(agent, flavorId: 'work'),
    ]);

    expect(registry.find(agent)?.flavorId, isNull);
    expect(registry.find(agent, flavorId: 'work')?.flavorId, 'work');
    expect(registry.all, hasLength(2));
  });

  test('registry rejects duplicate keys and missing required entries', () {
    expect(
      () => ProviderUiRegistry([_Contribution(agent), _Contribution(agent)]),
      throwsArgumentError,
    );
    final registry = ProviderUiRegistry([_Contribution(agent)]);
    expect(() => registry.require(const AgentId('codex')), throwsArgumentError);
  });

  testWidgets('form contribution receives typed provider and localization', (
    tester,
  ) async {
    late ProviderFormSectionProps received;
    final contribution = _FormContribution(agent, (props) => received = props);
    final registry = ProviderUiRegistry([contribution]);
    final localization = const _Localization();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) => registry
              .require(agent)
              .buildForm(
                context,
                ProviderFormSectionProps(
                  provider: provider,
                  localization: localization,
                  onChanged: (_) {},
                  onCredentialFieldChanged: (_) {},
                ),
              ),
        ),
      ),
    );

    expect(received.provider, same(provider));
    expect(received.localization, same(localization));
    expect(contribution.built, isTrue);
  });
}

class _FormContribution extends _Contribution {
  _FormContribution(super.agentId, this.onBuilt);

  final ValueChanged<ProviderFormSectionProps> onBuilt;
  bool built = false;

  @override
  Widget buildForm(BuildContext context, ProviderFormSectionProps props) {
    built = true;
    onBuilt(props);
    return const SizedBox();
  }
}
