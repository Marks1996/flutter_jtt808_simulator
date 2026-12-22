import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../providers/simulator_provider.dart';
import '../widgets/sim_ui.dart';
import '../widgets/terminal_editor.dart';

/// 创建单车临时行程（对标 jtt808-simulator）：
/// 选一条线路 + 复用已有设备或快捷新建设备，点一下“启动行程”即可发车并进入监控。
class TripCreatePage extends StatefulWidget {
  const TripCreatePage({
    super.key,
    required this.controller,
    this.initialRouteId,
    this.initialTerminalId,
    required this.onOpenRoutes,
    required this.onOpenTerminals,
    required this.onTripStarted,
  });

  final SimulatorController controller;
  final String? initialRouteId;
  final String? initialTerminalId;
  final VoidCallback onOpenRoutes;
  final VoidCallback onOpenTerminals;
  final ValueChanged<String> onTripStarted;

  @override
  State<TripCreatePage> createState() => _TripCreatePageState();
}

class _TripCreatePageState extends State<TripCreatePage> {
  static const _newTerminalValue = '__new__';
  final _form = GlobalKey<FormState>();
  late String? _routeId;
  String? _selectedTerminalId;
  late final TextEditingController _plate;
  late final TextEditingController _terminalId;
  late final TextEditingController _phone;
  late final TextEditingController _mileage;
  late final TextEditingController _host;
  late final TextEditingController _port;
  bool _loop = true;
  RequestState<void> _starting = const RequestInitial();

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    _routeId = c.routes.any((r) => r.id == widget.initialRouteId)
        ? widget.initialRouteId
        : c.routes.firstOrNull?.id;
    final defaults = _nextDefaults();
    _plate = TextEditingController(text: defaults.plate);
    _terminalId = TextEditingController(text: defaults.terminalId);
    _phone = TextEditingController(text: defaults.phone);
    _mileage = TextEditingController(text: '0');
    _host = TextEditingController(text: defaults.host);
    _port = TextEditingController(text: '${defaults.port}');

    final initialTerminal = widget.initialTerminalId == null
        ? null
        : c.terminals.where((t) => t.id == widget.initialTerminalId).firstOrNull;
    if (initialTerminal != null) {
      _applyTerminal(initialTerminal);
    }
  }

  ({String plate, String terminalId, String phone, String host, int port})
  _nextDefaults() {
    final c = widget.controller;
    final nextSeq = c.terminals.length + 1;
    final last = c.terminals.lastOrNull;
    final existingPhones = c.terminals.map((t) => t.phone).toSet();
    var phoneNum = 13800138000 + nextSeq;
    String nextPhone;
    do {
      nextPhone = phoneNum.toString().padLeft(12, '0');
      phoneNum++;
    } while (existingPhones.contains(nextPhone));
    return (
      plate: '京A${nextSeq.toString().padLeft(5, '0')}',
      terminalId: 'A${nextSeq.toString().padLeft(6, '0')}',
      phone: nextPhone,
      host: last?.host ?? '127.0.0.1',
      port: last?.port ?? 7100,
    );
  }

  void _applyTerminal(TerminalConfig terminal) {
    _selectedTerminalId = terminal.id;
    _plate.text = terminal.plate;
    _terminalId.text = terminal.terminalId;
    _phone.text = terminal.phone;
    _host.text = terminal.host;
    _port.text = '${terminal.port}';
  }

  void _resetToNewTerminal() {
    final defaults = _nextDefaults();
    _selectedTerminalId = null;
    _plate.text = defaults.plate;
    _terminalId.text = defaults.terminalId;
    _phone.text = defaults.phone;
    _host.text = defaults.host;
    _port.text = '${defaults.port}';
  }

  Future<void> _quickCreateTerminal() async {
    final created = await showTerminalEditor(context, widget.controller);
    if (created != null && mounted) {
      setState(() => _applyTerminal(created));
    }
  }

  @override
  void didUpdateWidget(covariant TripCreatePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialRouteId != oldWidget.initialRouteId &&
        widget.controller.routes.any((r) => r.id == widget.initialRouteId)) {
      _routeId = widget.initialRouteId;
    }
    if (widget.initialTerminalId != oldWidget.initialTerminalId &&
        widget.initialTerminalId != null) {
      final matched = widget.controller.terminals
          .where((t) => t.id == widget.initialTerminalId)
          .firstOrNull;
      if (matched != null) _applyTerminal(matched);
    }
  }

  @override
  void dispose() {
    _plate.dispose();
    _terminalId.dispose();
    _phone.dispose();
    _mileage.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate() || _routeId == null) return;
    setState(() => _starting = const RequestLoading());
    try {
      final task = await widget.controller.startTrip(
        routeId: _routeId!,
        existingTerminalId: _selectedTerminalId,
        plate: _plate.text,
        terminalIdCode: _terminalId.text,
        phone: _phone.text,
        host: _host.text,
        port: int.parse(_port.text.trim()),
        initialMileage: double.tryParse(_mileage.text.trim()) ?? 0,
        loop: _loop,
      );
      if (!mounted) return;
      setState(() => _starting = const RequestSuccess(null));
      ShadToaster.of(context).show(
        ShadToast(description: Text(tr('sim.trip_started'))),
      );
      widget.onTripStarted(task.id);
    } catch (error) {
      if (mounted) {
        setState(
          () => _starting = RequestFailure(
            UnknownFailure(simError(error), error: error),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final selectedRoute = c.routes.any((r) => r.id == _routeId)
        ? _routeId
        : c.routes.firstOrNull?.id;
    _routeId = selectedRoute;
    final selectedTerminal =
        c.terminals.any((t) => t.id == _selectedTerminalId)
        ? _selectedTerminalId
        : null;
    _selectedTerminalId = selectedTerminal;

    return SimPage(
      title: tr('sim.trip_create'),
      subtitle: tr('sim.trip_create_subtitle'),
      children: [
        if (c.routes.isEmpty)
          SimPanel(
            child: SimEmpty(
              title: tr('sim.no_routes'),
              message: tr('sim.trip_needs_route'),
              icon: Icons.route_outlined,
              action: SimButton(
                key: const ValueKey('trip-open-routes'),
                label: tr('sim.open_routes'),
                primary: true,
                icon: Icons.add,
                onPressed: widget.onOpenRoutes,
              ),
            ),
          )
        else
          Form(
            key: _form,
            child: SimPanel(
              title: tr('sim.trip_params'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_starting case RequestFailure(:final failure)) ...[
                    SimNotice(text: failure.message, error: true),
                    SizedBox(height: SimSpace.md),
                  ],
                  SimSelect<String>(
                    key: const ValueKey('trip-route-select'),
                    label: tr('sim.route'),
                    value: selectedRoute,
                    items: c.routes
                        .map(
                          (r) => SimOption(
                            value: r.id,
                            child: Text(
                              '${r.name} · ${r.distanceKm.toStringAsFixed(2)} km',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _starting.isLoading
                        ? null
                        : (v) => setState(() => _routeId = v),
                  ),
                  SizedBox(height: SimSpace.md),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final selector = SimSelect<String>(
                        key: const ValueKey('trip-terminal-select'),
                        label: tr('sim.trip_terminal_select'),
                        value: selectedTerminal ?? _newTerminalValue,
                        items: [
                          SimOption(
                            value: _newTerminalValue,
                            child: Text(
                              tr('sim.trip_new_terminal'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          for (final t in c.terminals)
                            SimOption(
                              value: t.id,
                              child: Text(
                                '${t.plate} · ${t.phone} · ${t.host}:${t.port}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _starting.isLoading
                            ? null
                            : (v) => setState(() {
                                if (v == null || v == _newTerminalValue) {
                                  _resetToNewTerminal();
                                } else {
                                  final matched = c.terminals
                                      .where((t) => t.id == v)
                                      .firstOrNull;
                                  if (matched != null) _applyTerminal(matched);
                                }
                              }),
                      );
                      final actions = Wrap(
                        spacing: SimSpace.sm,
                        runSpacing: SimSpace.sm,
                        children: [
                          SimButton(
                            key: const ValueKey('trip-quick-create-terminal'),
                            label: tr('sim.trip_quick_create_terminal'),
                            icon: Icons.add,
                            onPressed: _starting.isLoading
                                ? null
                                : _quickCreateTerminal,
                          ),
                          if (c.terminals.isNotEmpty)
                            SimButton(
                              key: const ValueKey('trip-open-terminals'),
                              label: tr('sim.terminals'),
                              icon: Icons.list_alt_outlined,
                              onPressed: _starting.isLoading
                                  ? null
                                  : widget.onOpenTerminals,
                            ),
                        ],
                      );
                      if (constraints.maxWidth < 600) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            selector,
                            SizedBox(height: SimSpace.sm),
                            actions,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(child: selector),
                          SizedBox(width: SimSpace.sm),
                          actions,
                        ],
                      );
                    },
                  ),
                  SizedBox(height: SimSpace.xs),
                  Text(
                    tr('sim.trip_terminal_hint'),
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(height: SimSpace.md),
                  SimFieldGrid(
                    children: [
                      SimField(
                        key: const ValueKey('trip-plate'),
                        label: tr('sim.field.plate'),
                        controller: _plate,
                        validator: simRequired,
                        enabled: !_starting.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('trip-terminal-id'),
                        label: tr('sim.field.terminalId'),
                        controller: _terminalId,
                        validator: (v) =>
                            RegExp(r'^[A-Za-z0-9]{1,7}$').hasMatch(v ?? '')
                            ? null
                            : tr('sim.identity_terminal_hint'),
                        enabled: !_starting.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('trip-phone'),
                        label: tr('sim.field.phone'),
                        controller: _phone,
                        keyboardType: TextInputType.number,
                        validator: (v) =>
                            RegExp(r'^\d{11,12}$').hasMatch((v ?? '').trim())
                            ? null
                            : tr('sim.errors.invalid_phone'),
                        enabled: !_starting.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('trip-mileage'),
                        label: tr('sim.field.mileage'),
                        controller: _mileage,
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          final n = double.tryParse((v ?? '').trim());
                          return n == null || n < 0
                              ? tr('sim.errors.invalid_flags')
                              : null;
                        },
                        enabled: !_starting.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('trip-host'),
                        label: tr('sim.field.host'),
                        controller: _host,
                        validator: simRequired,
                        enabled: !_starting.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('trip-port'),
                        label: tr('sim.field.port'),
                        controller: _port,
                        keyboardType: TextInputType.number,
                        validator: (v) => simIntRange(v, 1, 65535),
                        enabled: !_starting.isLoading,
                      ),
                    ],
                  ),
                  SizedBox(height: SimSpace.md),
                  ShadSwitch(
                    value: _loop,
                    enabled: !_starting.isLoading,
                    label: Text(
                      tr('sim.loop'),
                      style: context.textTheme.bodyMedium,
                    ),
                    sublabel: Text(
                      tr('sim.loop_hint'),
                      style: context.textTheme.bodySmall,
                    ),
                    onChanged: (v) => setState(() => _loop = v),
                  ),
                  SizedBox(height: SimSpace.lg),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final fullWidth = constraints.maxWidth < 420;
                      final button = SimButton(
                        key: const ValueKey('trip-start-btn'),
                        label: tr('sim.start_trip'),
                        primary: true,
                        fullWidth: fullWidth,
                        icon: Icons.play_arrow,
                        loading: _starting.isLoading,
                        onPressed: _starting.isLoading ? null : _submit,
                      );
                      return fullWidth
                          ? button
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: button,
                            );
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
