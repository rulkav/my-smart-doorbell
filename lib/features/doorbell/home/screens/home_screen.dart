import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/common/router.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/home/bloc/camera_catalog_cubit.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_catalog_service.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_selection_store.dart';
import 'package:my_smart_door_bell/features/doorbell/home/widgets/camera_card.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final CameraCatalogCubit _catalog = CameraCatalogCubit(
    CameraCatalogService(),
  );
  CameraSelectionStore get _selectionStore =>
      InjectorModule.locator<CameraSelectionStore>();

  @override
  void initState() {
    super.initState();
    _catalog.load();
  }

  @override
  void dispose() {
    _catalog.close();
    super.dispose();
  }

  Future<void> _openSetup() async {
    _selectionStore.clear();
    await context.push<void>(doorbellRoute);
    if (mounted) {
      await _catalog.load();
    }
  }

  Future<void> _openCamera(CameraCatalog catalog, AiwitDevice device) async {
    _selectionStore.select(CameraSelection(catalog: catalog, device: device));
    await context.push<void>(doorbellRoute);
    if (mounted) {
      await _catalog.load();
    }
  }

  Future<void> _showHallHelp() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(LocaleKeys.cameras_hall.tr()),
      content: Text(LocaleKeys.cameras_hall_help.tr()),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(LocaleKeys.cameras_close.tr()),
        ),
      ],
    ),
  );

  String _status(AiwitDevice? device, CameraCatalogStatus status) {
    if (status == CameraCatalogStatus.loading) {
      return LocaleKeys.cameras_loading.tr();
    }
    if (device == null) {
      return LocaleKeys.cameras_not_connected.tr();
    }
    final battery = device.battery;
    if (battery == null) {
      return LocaleKeys.cameras_battery_unavailable.tr();
    }
    return battery.isCharging
        ? LocaleKeys.cameras_battery_charging.tr(args: ['${battery.percent}'])
        : LocaleKeys.cameras_battery.tr(args: ['${battery.percent}']);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          LocaleKeys.cameras_title.tr(),
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        actions: [
          IconButton(
            tooltip: LocaleKeys.cameras_refresh.tr(),
            onPressed: _catalog.load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: LocaleKeys.cameras_history.tr(),
            onPressed: () => context.push(doorbellEventsRoute),
            icon: const Icon(Icons.history),
          ),
          IconButton(
            tooltip: LocaleKeys.recording_settings_title.tr(),
            onPressed: () => context.push(doorbellSettingsRoute),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: BlocBuilder<CameraCatalogCubit, CameraCatalogState>(
        bloc: _catalog,
        builder: (context, state) {
          final catalog = state.catalog;
          final doorbell = catalog?.doorbell;
          final hall = catalog?.hall;
          return RefreshIndicator(
            onRefresh: _catalog.load,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 720 ? 3 : 2;
                return CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          LocaleKeys.cameras_section.tr(args: ['2']),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverGrid(
                        delegate: SliverChildListDelegate([
                          CameraCard(
                            title: LocaleKeys.cameras_doorbell.tr(),
                            imagePath:
                                'assets/images/camera_cards/doorbell.png',
                            status: _status(doorbell, state.status),
                            connected: doorbell != null,
                            onTap: state.status == CameraCatalogStatus.loading
                                ? null
                                : catalog != null && doorbell != null
                                ? () => _openCamera(catalog, doorbell)
                                : _openSetup,
                          ),
                          CameraCard(
                            title: LocaleKeys.cameras_hall.tr(),
                            imagePath: 'assets/images/camera_cards/hall.png',
                            status: _status(hall, state.status),
                            connected: hall != null,
                            onTap: state.status == CameraCatalogStatus.loading
                                ? null
                                : catalog != null && hall != null
                                ? () => _openCamera(catalog, hall)
                                : _showHallHelp,
                          ),
                        ]),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                          mainAxisExtent: constraints.maxWidth < 360
                              ? 196
                              : 225,
                        ),
                      ),
                    ),
                    if (state.status == CameraCatalogStatus.needsAccount ||
                        state.status == CameraCatalogStatus.empty ||
                        state.status == CameraCatalogStatus.failure)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                state.status == CameraCatalogStatus.needsAccount
                                    ? LocaleKeys.cameras_account_needed.tr()
                                    : state.status == CameraCatalogStatus.empty
                                    ? LocaleKeys.cameras_no_devices.tr()
                                    : LocaleKeys.cameras_load_failed.tr(),
                              ),
                              if (state.status == CameraCatalogStatus.failure &&
                                  state.error != null)
                                Text(
                                  state.error!,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed:
                                    state.status == CameraCatalogStatus.failure
                                    ? _catalog.load
                                    : _openSetup,
                                child: Text(
                                  state.status == CameraCatalogStatus.failure
                                      ? LocaleKeys.cameras_retry.tr()
                                      : LocaleKeys.cameras_connect.tr(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}
