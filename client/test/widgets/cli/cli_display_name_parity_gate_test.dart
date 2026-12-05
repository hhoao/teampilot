import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_extensions.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/cli/cli_display_name.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  setUpAll(() {
    AgentCatalog.instance.configureForTestWithNoopPorts();
  });

  test('usage labels share the localized display-name path', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();
    final catalog = AgentCatalog.instance;

    for (final id in catalog.builtInIds) {
      expect(
        usageCliLabel(id, en, registry: AgentCatalog.instance),
        cliDisplayName(id, en, registry: AgentCatalog.instance),
      );
      expect(
        usageCliLabel(id, zh, registry: AgentCatalog.instance),
        cliDisplayName(id, zh, registry: AgentCatalog.instance),
      );
    }
  });

  test('capability lookup uses the shared localization mapping', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();
    final catalog = AgentCatalog.instance;

    for (final id in catalog.builtInIds) {
      final executable = catalog.capability<CliExecutableCapability>(id)!;
      final enLabel = en.appProviderToolLabel(executable.labelKey);
      final zhLabel = zh.appProviderToolLabel(executable.labelKey);
      expect(enLabel, isNot(executable.labelKey), reason: id.value);
      expect(zhLabel, isNot(executable.labelKey), reason: id.value);
      expect(enLabel, isNot(id.value), reason: id.value);
      expect(zhLabel, isNot(id.value), reason: id.value);
      expect(enLabel, cliDisplayName(id, en, registry: AgentCatalog.instance));
      expect(zhLabel, cliDisplayName(id, zh, registry: AgentCatalog.instance));
    }
  });

  test('localized names keep explicit English and Chinese values', () {
    const qoderCn = AgentId('qoder-cn');
    const grok = AgentId('grok');
    expect(
      cliDisplayName(
        qoderCn,
        AppLocalizationsEn(),
        registry: AgentCatalog.instance,
      ),
      'Qoder CN',
    );
    expect(
      cliDisplayName(
        qoderCn,
        AppLocalizationsZh(),
        registry: AgentCatalog.instance,
      ),
      'Qoder 国内版',
    );
    expect(
      cliDisplayName(
        grok,
        AppLocalizationsEn(),
        registry: AgentCatalog.instance,
      ),
      'Grok CLI',
    );
    expect(
      cliDisplayName(
        grok,
        AppLocalizationsZh(),
        registry: AgentCatalog.instance,
      ),
      'Grok CLI',
    );
  });

  test('unknown label keys are returned verbatim', () {
    expect(
      AppLocalizationsEn().appProviderToolLabel('toolUnknown'),
      'toolUnknown',
    );
  });
}
