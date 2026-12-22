import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../providers/simulator_provider.dart';
import '../widgets/sim_ui.dart';

/// 批量创建行程 / 压力测试（对标 jtt808-simulator）：
/// 支持随机分配或指定线路，通过 `%0Nd` 模板一键生成并启动多车连接。
class BatchTripsPage extends StatefulWidget {
  const BatchTripsPage({
    super.key,
    required this.controller,
    required this.onOpenRoutes,
    required this.onBatchStarted,
  });

  final SimulatorController controller;
  final VoidCallback onOpenRoutes;
  final VoidCallback onBatchStarted;

  @override
  State<BatchTripsPage> createState() => _BatchTripsPageState();
}

class _BatchTripsPageState extends State<BatchTripsPage> {
  final _form = GlobalKey<FormState>();
  String _selectedRouteId = ''; // 空字符串表示“全部线路随机分配”
  late final TextEditingController _count;
  late final TextEditingController _platePattern;
  late final TextEditingController _terminalIdPattern;
  late final TextEditingController _phonePattern;
  late final TextEditingController _host;
  late final TextEditingController _port;
  bool _loop = true;
  RequestState<void> _running = const RequestInitial();

  @override
  void initState() {
    super.initState();
    final last = widget.controller.terminals.lastOrNull;
    _count = TextEditingController(text: '10');
    _platePattern = TextEditingController(text: '京A%05d');
    _terminalIdPattern = TextEditingController(text: 'A%06d');
    _phonePattern = TextEditingController(text: '013800%06d');
    _host = TextEditingController(text: last?.host ?? '127.0.0.1');
    _port = TextEditingController(text: '${last?.port ?? 7100}');
  }

  @override
  void dispose() {
    _count.dispose();
    _platePattern.dispose();
    _terminalIdPattern.dispose();
    _phonePattern.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _running = const RequestLoading());
    try {
      final created = await widget.controller.startBatchTrips(
        routeIds: _selectedRouteId.isEmpty ? const [] : [_selectedRouteId],
        count: int.parse(_count.text.trim()),
        platePattern: _platePattern.text,
        terminalIdPattern: _terminalIdPattern.text,
        phonePattern: _phonePattern.text,
        host: _host.text,
        port: int.parse(_port.text.trim()),
        loop: _loop,
      );
      if (!mounted) return;
      setState(() => _running = const RequestSuccess(null));
      ShadToaster.of(context).show(
        ShadToast(
          description: Text(
            tr(
              'sim.batch_started',
              namedArgs: {'count': '${created.length}'},
            ),
          ),
        ),
      );
      widget.onBatchStarted();
    } catch (error) {
      if (mounted) {
        setState(
          () => _running = RequestFailure(
            UnknownFailure(simError(error), error: error),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final sample1 =
        '${SimulatorController.formatBatchPattern(_platePattern.text, 1)} · '
        '${SimulatorController.formatBatchPattern(_terminalIdPattern.text, 1)} · '
        '${SimulatorController.formatBatchPattern(_phonePattern.text, 1)}';
    final sample2 =
        '${SimulatorController.formatBatchPattern(_platePattern.text, 2)} · '
        '${SimulatorController.formatBatchPattern(_terminalIdPattern.text, 2)} · '
        '${SimulatorController.formatBatchPattern(_phonePattern.text, 2)}';

    return SimPage(
      title: tr('sim.batch_trips'),
      subtitle: tr('sim.batch_trips_subtitle'),
      children: [
        if (c.routes.isEmpty)
          SimPanel(
            child: SimEmpty(
              title: tr('sim.no_routes'),
              message: tr('sim.trip_needs_route'),
              icon: Icons.route_outlined,
              action: SimButton(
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
              title: tr('sim.batch_params'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_running case RequestFailure(:final failure)) ...[
                    SimNotice(text: failure.message, error: true),
                    SizedBox(height: SimSpace.md),
                  ],
                  SimSelect<String>(
                    key: const ValueKey('batch-route-select'),
                    label: tr('sim.route'),
                    value:
                        _selectedRouteId.isEmpty ||
                            c.routes.any((r) => r.id == _selectedRouteId)
                        ? _selectedRouteId
                        : '',
                    items: [
                      SimOption(
                        value: '',
                        child: Text(tr('sim.batch_random_route')),
                      ),
                      ...c.routes.map(
                        (r) => SimOption(
                          value: r.id,
                          child: Text(
                            '${r.name} · ${r.distanceKm.toStringAsFixed(2)} km',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: _running.isLoading
                        ? null
                        : (v) => setState(() => _selectedRouteId = v ?? ''),
                  ),
                  SizedBox(height: SimSpace.md),
                  SimFieldGrid(
                    children: [
                      SimField(
                        key: const ValueKey('batch-count'),
                        label: tr('sim.batch_count'),
                        controller: _count,
                        keyboardType: TextInputType.number,
                        validator: (v) => simIntRange(v, 1, 500),
                        enabled: !_running.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('batch-plate-pattern'),
                        label: tr('sim.batch_plate_pattern'),
                        controller: _platePattern,
                        validator: simRequired,
                        onChanged: (_) => setState(() {}),
                        enabled: !_running.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('batch-terminal-pattern'),
                        label: tr('sim.batch_terminal_pattern'),
                        controller: _terminalIdPattern,
                        validator: simRequired,
                        onChanged: (_) => setState(() {}),
                        enabled: !_running.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('batch-phone-pattern'),
                        label: tr('sim.batch_phone_pattern'),
                        controller: _phonePattern,
                        validator: simRequired,
                        onChanged: (_) => setState(() {}),
                        enabled: !_running.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('batch-host'),
                        label: tr('sim.field.host'),
                        controller: _host,
                        validator: simRequired,
                        enabled: !_running.isLoading,
                      ),
                      SimField(
                        key: const ValueKey('batch-port'),
                        label: tr('sim.field.port'),
                        controller: _port,
                        keyboardType: TextInputType.number,
                        validator: (v) => simIntRange(v, 1, 65535),
                        enabled: !_running.isLoading,
                      ),
                    ],
                  ),
                  SizedBox(height: SimSpace.md),
                  SimNotice(
                    text: '${tr('sim.batch_preview')}\n#1: $sample1\n#2: $sample2',
                  ),
                  SizedBox(height: SimSpace.md),
                  ShadSwitch(
                    value: _loop,
                    enabled: !_running.isLoading,
                    label: Text(
                      tr('sim.loop'),
                      style: context.textTheme.bodyMedium,
                    ),
                    onChanged: (v) => setState(() => _loop = v),
                  ),
                  SizedBox(height: SimSpace.lg),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final fullWidth = constraints.maxWidth < 420;
                      final button = SimButton(
                        key: const ValueKey('batch-start-btn'),
                        label: tr('sim.batch_start'),
                        primary: true,
                        fullWidth: fullWidth,
                        icon: Icons.rocket_launch_outlined,
                        loading: _running.isLoading,
                        onPressed: _running.isLoading ? null : _submit,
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
