import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_catalog_service.dart';

enum CameraCatalogStatus { loading, needsAccount, ready, empty, failure }

class CameraCatalogState {
  const CameraCatalogState({required this.status, this.catalog, this.error});

  final CameraCatalogStatus status;
  final CameraCatalog? catalog;
  final String? error;
}

class CameraCatalogCubit extends Cubit<CameraCatalogState> {
  CameraCatalogCubit(this._service)
    : super(const CameraCatalogState(status: CameraCatalogStatus.loading));

  final CameraCatalogService _service;
  bool _loading = false;

  Future<void> load() async {
    if (_loading) {
      return;
    }
    _loading = true;
    emit(const CameraCatalogState(status: CameraCatalogStatus.loading));
    try {
      final catalog = await _service.load();
      if (isClosed) {
        return;
      }
      if (catalog == null) {
        emit(
          const CameraCatalogState(status: CameraCatalogStatus.needsAccount),
        );
      } else {
        emit(
          CameraCatalogState(
            status: catalog.devices.isEmpty
                ? CameraCatalogStatus.empty
                : CameraCatalogStatus.ready,
            catalog: catalog,
          ),
        );
      }
    } catch (error) {
      if (!isClosed) {
        emit(
          CameraCatalogState(
            status: CameraCatalogStatus.failure,
            error: error.toString(),
          ),
        );
      }
    } finally {
      _loading = false;
    }
  }
}
