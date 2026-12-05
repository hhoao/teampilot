import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  group('apiModelCatalogModelsUri', () {
    test('falls back to the protocol default for an empty base URL', () {
      expect(
        apiModelCatalogModelsUri('', ApiModelCatalogProtocol.openAi).toString(),
        'https://api.openai.com/v1/models',
      );
      expect(
        apiModelCatalogModelsUri(
          '   ',
          ApiModelCatalogProtocol.anthropic,
        ).toString(),
        'https://api.anthropic.com/v1/models',
      );
    });

    test('normalizes /v1, /v1/ and a bare host to one URI', () {
      final a = apiModelCatalogModelsUri(
        'https://x.com/v1',
        ApiModelCatalogProtocol.openAi,
      );
      final b = apiModelCatalogModelsUri(
        'https://x.com/v1/',
        ApiModelCatalogProtocol.openAi,
      );
      final c = apiModelCatalogModelsUri(
        'https://x.com',
        ApiModelCatalogProtocol.openAi,
      );
      expect(a.toString(), 'https://x.com/v1/models');
      expect(b.toString(), a.toString());
      expect(c.toString(), a.toString());
    });

    test('keeps an existing /models suffix', () {
      expect(
        apiModelCatalogModelsUri(
          'https://x.com/v1/models',
          ApiModelCatalogProtocol.openAi,
        ).toString(),
        'https://x.com/v1/models',
      );
    });
  });

  group('apiModelCatalogSourceKey', () {
    test('normalized spellings share one key', () {
      expect(
        apiModelCatalogSourceKey(
          'https://x.com/v1',
          ApiModelCatalogProtocol.openAi,
        ),
        apiModelCatalogSourceKey(
          'https://x.com/v1/',
          ApiModelCatalogProtocol.openAi,
        ),
      );
      expect(
        apiModelCatalogSourceKey(
          'https://x.com/v1',
          ApiModelCatalogProtocol.openAi,
        ),
        'api:https://x.com/v1/models',
      );
    });

    test('a trailing slash on /models shares one key', () {
      expect(
        apiModelCatalogSourceKey(
          'https://x.com/v1/models/',
          ApiModelCatalogProtocol.openAi,
        ),
        apiModelCatalogSourceKey(
          'https://x.com/v1/models',
          ApiModelCatalogProtocol.openAi,
        ),
      );
    });
  });
}
