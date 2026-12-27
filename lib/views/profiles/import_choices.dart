import 'package:fl_clash/common/common.dart';
import 'package:material_ui/material_ui.dart';

/// The chosen mode/target format and the panel rules to keep in Network mode.
/// A null result means the user dismissed the dialog; defaults remain intact.
class SubscriptionImportChoice {
  const SubscriptionImportChoice({
    required this.network,
    required this.simple,
    required this.services,
  });

  final bool network;
  final bool simple;
  final List<String> services;
}

/// Ask only when there is a real choice: two usable target formats and/or
/// service-specific routing rules. A target that cannot run is never offered.
Future<SubscriptionImportChoice?> showSubscriptionImportDialog(
  BuildContext context, {
  required bool networkAvailable,
  required bool simpleAvailable,
  bool convertibleToNetwork = false,
  required List<String> services,
}) {
  return showDialog<SubscriptionImportChoice>(
    context: context,
    builder: (context) => _ImportChoicesDialog(
      networkAvailable: networkAvailable,
      simpleAvailable: simpleAvailable,
      convertibleToNetwork: convertibleToNetwork,
      services: services,
    ),
  );
}

class _ImportChoicesDialog extends StatefulWidget {
  const _ImportChoicesDialog({
    required this.networkAvailable,
    required this.simpleAvailable,
    required this.convertibleToNetwork,
    required this.services,
  });

  final bool networkAvailable;
  final bool simpleAvailable;
  final bool convertibleToNetwork;
  final List<String> services;

  @override
  State<_ImportChoicesDialog> createState() => _ImportChoicesDialogState();
}

class _ImportChoicesDialogState extends State<_ImportChoicesDialog> {
  late bool network = widget.networkAvailable && !widget.convertibleToNetwork;
  late bool simple = widget.simpleAvailable;
  late final selected = widget.services.toSet();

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
              if (widget.services.isNotEmpty && network) ...[
                Text(l10n.specialRules),
                for (final service in widget.services)
                  CheckboxListTile(
                    title: Text(service),
                    value: selected.contains(service),
                    onChanged: (value) => setState(() {
                      if (value == true) {
                        selected.add(service);
                      } else {
                        selected.remove(service);
                      }
                    }),
                  ),
              ],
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
                  SubscriptionImportChoice(
                    network: network,
                    simple: simple,
                    services: [
                      for (final item in widget.services)
                        if (selected.contains(item)) item,
                    ],
                  ),
                )
              : null,
          child: Text(l10n.import),
        ),
      ],
    );
  }
}
