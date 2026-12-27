import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/subscription_availability.dart';
import 'package:fl_clash/core/subscription_formats.dart';
import 'package:fl_clash/models/provider_headers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaml/yaml.dart';

/// The saved Mihomo body may be an automatic reading of the *same* Xray link
/// list, not a second panel-owned format. Check the generated policy and every
/// endpoint, so an independent YAML document still prompts for a slot.
bool isPlainXrayLinkList(String networkBody, String? simpleBody) {
  if (simpleBody == null ||
      detectFormat(simpleBody) != SubscriptionFormat.xray ||
      isClientConfig(simpleBody)) {
    return false;
  }
  try {
    final document = loadYaml(networkBody);
    if (document is! Map ||
        document.keys.toSet().difference({
          'proxies',
          'proxy-groups',
          'rules',
        }).isNotEmpty) {
      return false;
    }
    final proxies = document['proxies'];
    final groups = document['proxy-groups'];
    final rules = document['rules'];
    if (proxies is! List ||
        proxies.isEmpty ||
        groups is! List ||
        groups.length != 1 ||
        groups.single is! Map ||
        rules is! List ||
        rules.length != 1) {
      return false;
    }
    final group = groups.single as Map;
    if (group['type'] != 'select' ||
        group['name'] is! String ||
        rules.single != 'MATCH,${group['name']}' ||
        group['proxies'] is! List ||
        (group['proxies'] as List).join('\u0000') !=
            proxies
                .map((node) => node is Map ? node['name'] : null)
                .join('\u0000')) {
      return false;
    }
    final links = parseShareLinks(simpleBody);
    if (links.length != proxies.length) return false;
    String endpoint(Map node) => '${node['server']}:${node['port']}';
    final fromLinks = [for (final node in links) endpoint(node)]..sort();
    final fromNetwork = [
      for (final node in proxies)
        if (node is Map) endpoint(node),
    ]..sort();
    return fromNetwork.length == proxies.length &&
        fromLinks.join('\u0000') == fromNetwork.join('\u0000');
  } catch (_) {
    return false;
  }
}

/// Recognize the owner's panel by its public branding, never by a credential URL.
/// Its profile-title contains usage/status after the exact `portal-connect` name;
/// the public web-page header is an independent fallback when the title changes.
bool isOwnerSubscription(ProviderHeaders headers) {
  final name = headers.displayName?.toLowerCase();
  final site = Uri.tryParse(headers.webPageUrl ?? '')?.host.toLowerCase();
  return name == 'portal-connect' ||
      site == 'portal-connect.io' ||
      (site?.endsWith('.portal-connect.io') ?? false);
}

/// Routing-group availability is not a format ambiguity. A single usable
/// format keeps the downloaded document and its default rules without a prompt.
bool shouldAskSubscriptionImportChoice({
  required bool networkAvailable,
  required bool simpleAvailable,
  bool ownerProvider = false,
}) => !ownerProvider && networkAvailable && simpleAvailable;

/// The chosen slots. A null result means the user dismissed the dialog.
class SubscriptionImportChoice {
  const SubscriptionImportChoice({required this.network, required this.simple});

  final bool network;
  final bool simple;
}

/// Ask only when two usable target formats exist; service routing is preserved.
Future<SubscriptionImportChoice?> showSubscriptionImportDialog(
  BuildContext context, {
  required bool networkAvailable,
  required bool simpleAvailable,
  bool convertibleToNetwork = false,
}) {
  return showDialog<SubscriptionImportChoice>(
    context: context,
    builder: (context) => _ImportChoicesDialog(
      networkAvailable: networkAvailable,
      simpleAvailable: simpleAvailable,
      convertibleToNetwork: convertibleToNetwork,
    ),
  );
}

class _ImportChoicesDialog extends StatefulWidget {
  const _ImportChoicesDialog({
    required this.networkAvailable,
    required this.simpleAvailable,
    required this.convertibleToNetwork,
  });

  final bool networkAvailable;
  final bool simpleAvailable;
  final bool convertibleToNetwork;

  @override
  State<_ImportChoicesDialog> createState() => _ImportChoicesDialogState();
}

class _ImportChoicesDialogState extends State<_ImportChoicesDialog> {
  late bool network = widget.networkAvailable && !widget.convertibleToNetwork;
  late bool simple = widget.simpleAvailable;

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return AlertDialog(
      title: Text(l10n.import),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.networkAvailable)
                CheckboxListTile(
                  title: Text(l10n.formatModeNetwork),
                  subtitle: const Text('Mihomo'),
                  value: network,
                  onChanged: (value) =>
                      setState(() => network = value ?? false),
                ),
              if (widget.convertibleToNetwork)
                Text(l10n.subscriptionNodeConversionWarning),
              if (widget.simpleAvailable)
                CheckboxListTile(
                  title: Text(l10n.formatModeSimple),
                  subtitle: const Text('Xray / WireGuard'),
                  value: simple,
                  onChanged: (value) => setState(() => simple = value ?? false),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: network || simple
              ? () => Navigator.pop(
                  context,
                  SubscriptionImportChoice(network: network, simple: simple),
                )
              : null,
          child: Text(l10n.import),
        ),
      ],
    );
  }
}
