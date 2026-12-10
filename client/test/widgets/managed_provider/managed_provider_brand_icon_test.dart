import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/widgets/managed_provider/managed_provider_brand_icon.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

ManagedProvider _provider({
  String queryId = 'http-json',
  String name = 'Example',
  String url = 'https://example.test/usage',
}) => ManagedProvider(
  id: 'p1',
  name: name,
  kind: ManagedProviderKind.apiBalance,
  queryId: queryId,
  credentialSource: const ManagedProviderOwnSecret(
    secretRef: 'managed-provider:p1',
  ),
  endpointConfig: ManagedProviderEndpointConfig(url: url),
);

void main() {
  test('Codex host uses bundled openai', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'Codex',
          url: 'https://chatgpt.com/backend-api/wham/usage',
        ).copyWith(kind: ManagedProviderKind.subscriptionQuota),
      ),
      const ManagedProviderBrandIconSpec.bundled('openai'),
    );
  });

  test('Claude host uses bundled claude', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'Claude Code',
          url: 'https://api.anthropic.com/api/oauth/usage',
        ).copyWith(kind: ManagedProviderKind.subscriptionQuota),
      ),
      const ManagedProviderBrandIconSpec.bundled('claude'),
    );
  });

  test('Cursor host uses bundled cursor', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'Cursor',
          url: 'https://cursor.com/api/usage-summary',
        ).copyWith(kind: ManagedProviderKind.subscriptionQuota),
      ),
      const ManagedProviderBrandIconSpec.bundled('cursor'),
    );
  });

  test('Grok host uses bundled grok', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'Grok / Cursor / X',
          url:
              'https://grok.com/dashboard/api/dashboard/v2/usage-status?scope=user',
        ).copyWith(kind: ManagedProviderKind.subscriptionQuota),
      ),
      const ManagedProviderBrandIconSpec.bundled('grok'),
    );
  });

  test('DeepSeek host or name uses bundled deepseek', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider(name: 'Other', url: 'https://api.deepseek.com/user/balance'),
      ),
      const ManagedProviderBrandIconSpec.bundled('deepseek'),
    );
    expect(
      resolveManagedProviderBrandIcon(_provider(name: 'DeepSeek')),
      const ManagedProviderBrandIconSpec.bundled('deepseek'),
    );
  });

  test('OpenCode host uses bundled opencode', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'OpenCode Go',
          url: 'https://opencode.ai/zen/go/v1/usage',
        ).copyWith(kind: ManagedProviderKind.subscriptionQuota),
      ),
      const ManagedProviderBrandIconSpec.bundled('opencode'),
    );
  });

  test('CodeBuddy host or name uses bundled codebuddy', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'Other',
          url:
              'https://www.codebuddy.cn/billing/meter/get-user-resource-summary',
        ),
      ),
      const ManagedProviderBrandIconSpec.bundled('codebuddy'),
    );
    expect(
      resolveManagedProviderBrandIcon(_provider(name: 'CodeBuddy')),
      const ManagedProviderBrandIconSpec.bundled('codebuddy'),
    );
  });

  test('Qoder host or name uses bundled qoder', () {
    // Preset endpoints resolve by host even when the provider is renamed.
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'Custom',
          url: 'https://openapi.qoder.sh/api/v2/quota/usage',
        ),
      ),
      const ManagedProviderBrandIconSpec.bundled('qoder'),
    );
    expect(
      resolveManagedProviderBrandIcon(
        _provider(
          name: 'Custom',
          url: 'https://openapi.qoder.com.cn/api/v2/quota/usage',
        ),
      ),
      const ManagedProviderBrandIconSpec.bundled('qoder'),
    );
    // Name fallback for non-preset endpoints.
    expect(
      resolveManagedProviderBrandIcon(_provider(name: 'Qoder')),
      const ManagedProviderBrandIconSpec.bundled('qoder'),
    );
    expect(
      resolveManagedProviderBrandIcon(_provider(name: 'Qoder CN')),
      const ManagedProviderBrandIconSpec.bundled('qoder'),
    );
  });

  test('https brand.iconUrl wins after host maps', () {
    expect(
      resolveManagedProviderBrandIcon(
        _provider().copyWith(
          brand: ManagedProviderBrand(iconUrl: 'https://cdn.example/icon.png'),
        ),
      ),
      const ManagedProviderBrandIconSpec.remote('https://cdn.example/icon.png'),
    );
  });

  test('unknown host falls back to initials', () {
    expect(
      resolveManagedProviderBrandIcon(_provider(name: 'Acme')),
      const ManagedProviderBrandIconSpec.initials('Acme'),
    );
  });
}
