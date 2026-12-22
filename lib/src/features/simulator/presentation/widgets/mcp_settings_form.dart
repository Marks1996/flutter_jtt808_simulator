import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/mcp_provider.dart';
import '../providers/simulator_provider.dart';
import 'sim_ui.dart';

class McpSettingsForm extends ConsumerStatefulWidget {
  const McpSettingsForm({super.key, required this.controller});
  final SimulatorController controller;

  @override
  ConsumerState<McpSettingsForm> createState() => _McpSettingsFormState();
}

class _McpSettingsFormState extends ConsumerState<McpSettingsForm> {
  final _form = GlobalKey<FormState>();
  late McpSettings _saved = widget.controller.workspace.mcp;
  late bool _enabled = _saved.enabled;
  late final _port = TextEditingController(text: '${_saved.port}');
  late final _token = TextEditingController(text: _saved.authToken);
  RequestState<void> _save = const RequestInitial();

  McpSettings get _value => McpSettings(
    enabled: _enabled,
    port: int.tryParse(_port.text.trim()) ?? -1,
    authToken: _token.text.trim(),
  );

  @override
  void didUpdateWidget(covariant McpSettingsForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final value = widget.controller.workspace.mcp;
    if (value != _saved) {
      _saved = value;
      _enabled = value.enabled;
      _port.text = '${value.port}';
      _token.text = value.authToken;
    }
  }

  @override
  void dispose() {
    _port.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final value = _value;
    setState(() => _save = const RequestLoading());
    try {
      await widget.controller.setMcp(value);
      if (!mounted) return;
      setState(() {
        _saved = value;
        _save = widget.controller.saveState;
      });
      if (_save.isSuccess) {
        ShadToaster.of(
          context,
        ).show(ShadToast(description: Text(tr('sim.mcp.saved'))));
      }
    } catch (error) {
      if (mounted) {
        setState(() => _save = RequestFailure(UnknownFailure(simError(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(simulatorMcpProvider);
    final statusColor = service.isStarting
        ? context.appColors.warning
        : service.isRunning
        ? context.appColors.success
        : service.lastError != null
        ? context.colors.error
        : context.colors.onSurfaceVariant;
    final statusKey = service.isStarting
        ? 'sim.mcp.status_starting'
        : service.isRunning
        ? 'sim.mcp.status_running'
        : service.lastError != null
        ? 'sim.mcp.status_error'
        : 'sim.mcp.status_stopped';
    final displayUrl = service.endpointUrl ??
        (_value.validationKey == null ? _value.endpointUrl : _saved.endpointUrl);
    final configSource = _value.validationKey == null ? _value : _saved;

    return Form(
      key: _form,
      child: SimPanel(
        title: tr('sim.mcp.settings'),
        subtitle: tr('sim.mcp.settings_help'),
        trailing: ShadButton(
          key: const ValueKey('save-mcp'),
          size: ShadButtonSize.sm,
          enabled: !_save.isLoading && (_value != _saved || _save.isFailure),
          onPressed: _submit,
          child: Text(tr(_save.isLoading ? 'sim.saving' : 'sim.mcp.save')),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShadSwitch(
              key: const ValueKey('mcp-enabled'),
              value: _enabled,
              enabled: !_save.isLoading,
              label: Text(tr('sim.mcp.enabled')),
              sublabel: Text(
                tr('sim.mcp.enabled_help'),
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              onChanged: (value) => setState(() {
                _enabled = value;
                _save = const RequestInitial();
              }),
            ),
            SizedBox(height: SimSpace.md),
            Wrap(
              spacing: SimSpace.ms,
              runSpacing: SimSpace.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, color: statusColor, size: 8),
                    SizedBox(width: SimSpace.sm),
                    Text(
                      tr(statusKey),
                      style: context.textTheme.labelMedium?.copyWith(
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
                SelectableText(displayUrl, style: simCodeStyle(context)),
                SimIconButton(
                  tooltip: tr('sim.mcp.copy_url'),
                  icon: const Icon(Icons.copy_outlined, size: 15),
                  onPressed: () => simCopy(context, displayUrl),
                ),
              ],
            ),
            SizedBox(height: SimSpace.md),
            LayoutBuilder(
              builder: (context, constraints) {
                final fullWidth = constraints.maxWidth < 460;
                return Wrap(
                  spacing: SimSpace.md,
                  runSpacing: SimSpace.md,
                  children: [
                    SizedBox(
                      width: fullWidth
                          ? constraints.maxWidth
                          : constraints.maxWidth.clamp(0, 180).toDouble(),
                      child: ShadInputFormField(
                        key: const PageStorageKey('mcp-port'),
                        controller: _port,
                        enabled: !_save.isLoading,
                        label: Text(tr('sim.mcp.port')),
                        description: Text(tr('sim.mcp.port_help')),
                        keyboardType: TextInputType.number,
                        autocorrect: false,
                        onChanged: (_) => setState(() {
                          _save = const RequestInitial();
                        }),
                        validator: (value) {
                          final parsed = int.tryParse(value.trim());
                          return parsed == null || parsed < 1 || parsed > 65535
                              ? tr('sim.errors.invalid_mcp_port')
                              : null;
                        },
                      ),
                    ),
                    SizedBox(
                      width: fullWidth
                          ? constraints.maxWidth
                          : constraints.maxWidth.clamp(0, 420).toDouble(),
                      child: ShadInputFormField(
                        key: const PageStorageKey('mcp-token'),
                        controller: _token,
                        enabled: !_save.isLoading,
                        label: Text(tr('sim.mcp.token')),
                        description: Text(tr('sim.mcp.token_help')),
                        obscureText: true,
                        autocorrect: false,
                        onChanged: (_) => setState(() {
                          _save = const RequestInitial();
                        }),
                        validator: (value) =>
                            RegExp(r'\s').hasMatch(value.trim())
                            ? tr('sim.errors.invalid_mcp_token')
                            : null,
                      ),
                    ),
                  ],
                );
              },
            ),
            SizedBox(height: SimSpace.md),
            Wrap(
              spacing: SimSpace.ms,
              runSpacing: SimSpace.sm,
              children: [
                SimButton(
                  key: const ValueKey('generate-mcp-token'),
                  label: tr('sim.mcp.generate_token'),
                  icon: Icons.key_outlined,
                  onPressed: _save.isLoading
                      ? null
                      : () => setState(() {
                          _token.text = SimulatorMcpService.generateToken();
                          _save = const RequestInitial();
                        }),
                ),
                SimButton(
                  key: const ValueKey('copy-mcp-config'),
                  label: tr('sim.mcp.copy_config'),
                  icon: Icons.content_copy_outlined,
                  onPressed: () => simCopy(
                    context,
                    SimulatorMcpService.clientConfigJson(configSource),
                  ),
                ),
              ],
            ),
            SizedBox(height: SimSpace.md),
            Text(
              tr('sim.mcp.security_hint'),
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
            if (service.lastError case final error?) ...[
              SizedBox(height: SimSpace.md),
              SimNotice(
                text: tr(
                  'sim.mcp.start_failed',
                  namedArgs: {'error': error},
                ),
                error: true,
              ),
            ],
            if (_save case RequestFailure()) ...[
              SizedBox(height: SimSpace.md),
              SimNotice(text: tr('sim.save_failure'), error: true),
            ],
          ],
        ),
      ),
    );
  }
}
