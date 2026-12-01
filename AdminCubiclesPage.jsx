import React, { useState, useEffect } from 'react';
import {
  getAllCubiclesAdmin,
  createCubicleAdmin,
  updateCubicleAdmin,
  deleteCubicleAdmin,
  getAllResourcesAdmin
} from '../../services/adminService';
import {
  getCubicleMaintenancesAdmin,
  createCubicleMaintenanceAdmin,
  cancelCubicleMaintenanceAdmin,
} from '../../services/cubicleMaintenanceService';
import {
  getCubicleAdminBlocksAdmin,
  createCubicleAdminBlocksAdmin,
  cancelCubicleAdminBlockAdmin,
} from '../../services/cubicleAdminBlocksService';
import {
  getAdminCubicleHistory,
  CUBICLE_HISTORY_EVENT_TYPES,
  CUBICLE_HISTORY_EMPTY_MESSAGE,
  CUBICLE_HISTORY_LOAD_ERROR_MESSAGE,
} from '../../services/cubicleHistoryService';
import { getBuildings, getFloors } from '../../services/cubiculosService';
import CubicleStatusBadge from '../../components/CubicleStatusBadge';
import {
  DoorClosed,
  PlusCircle,
  Pencil,
  Trash2,
  AlertTriangle,
  CheckCircle2,
  XCircle,
  Clock,
  Loader2,
  RefreshCw,
  X,
  MapPin,
  Users,
  Sparkles,
  Layers,
  Wrench,
  ShieldAlert,
  Ban,
  History,
  ScrollText,
  Square,
  CheckSquare,
} from 'lucide-react';
import {
  buildStudentCountOptions,
  SELECT_PLACEHOLDER_LABEL,
} from '../../constants/formCatalogs';

export default function AdminCubiclesPage() {
  const [cubiculos, setCubiculos] = useState([]);
  const [resources, setResources] = useState([]);
  const [buildings, setBuildings] = useState([]);
  const [floors, setFloors] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Modales
  const [modalOpen, setModalOpen] = useState(false);
  const [editingCubicle, setEditingCubicle] = useState(null);
  const [formSubmitting, setFormSubmitting] = useState(false);
  const [formError, setFormError] = useState(null);

  // Campos del formulario
  const [formData, setFormData] = useState({
    nombre: '',
    codigo: '',
    capacidad: 4,
    estado: 'available',
    ubicacion: '',
    descripcion: '',
    area: '',
    building_id: '',
    floor_id: '',
  });
  const [selectedResourceIds, setSelectedResourceIds] = useState([]);

  // Modal de confirmación de eliminación
  const [deletingCubicle, setDeletingCubicle] = useState(null);
  const [deleteError, setDeleteError] = useState(null);
  const [isDeleting, setIsDeleting] = useState(false);

  // HU033: Mantenimiento programado
  const [maintenances, setMaintenances] = useState([]);
  const [maintForm, setMaintForm] = useState({
    cubiculoId: '',
    startAt: '',
    endAt: '',
    motivo: '',
    descripcion: '',
  });
  const [maintSubmitting, setMaintSubmitting] = useState(false);
  const [maintError, setMaintError] = useState(null);
  const [maintSuccess, setMaintSuccess] = useState(null);
  const [cancellingMaintId, setCancellingMaintId] = useState(null);

  // HU034: Bloqueos administrativos de horarios
  const [adminBlocks, setAdminBlocks] = useState([]);
  const [blockForm, setBlockForm] = useState({
    cubiculoIds: [],
    startAt: '',
    endAt: '',
    motivo: 'Evento institucional',
    descripcion: '',
  });
  const [blockSubmitting, setBlockSubmitting] = useState(false);
  const [blockError, setBlockError] = useState(null);
  const [blockSuccess, setBlockSuccess] = useState(null);
  const [cancellingBlockId, setCancellingBlockId] = useState(null);

  // HU035: Historial completo de cada cubículo
  const [historyCubiculoId, setHistoryCubiculoId] = useState('');
  const [selectedHistoryCubicle, setSelectedHistoryCubicle] = useState(null);
  const [historyModalOpen, setHistoryModalOpen] = useState(false);
  const [historyStartDate, setHistoryStartDate] = useState('');
  const [historyEndDate, setHistoryEndDate] = useState('');
  const [historyEventType, setHistoryEventType] = useState(CUBICLE_HISTORY_EVENT_TYPES.ALL);
  const [historyActiveTab, setHistoryActiveTab] = useState('resumen');
  const [cubicleHistory, setCubicleHistory] = useState(null);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [historyError, setHistoryError] = useState(null);

  const loadCubicleHistory = async (targetCubiculoId, overrides = {}) => {
    const rawId = targetCubiculoId ?? historyCubiculoId;
    const cubId = rawId ? String(rawId).trim() : '';
    if (!cubId) {
      setCubicleHistory(null);
      return;
    }

    setHistoryLoading(true);
    setHistoryError(null);

    try {
      const res = await getAdminCubicleHistory({
        cubiculoId: cubId,
        startDate: (overrides.startDate ?? historyStartDate) || null,
        endDate: (overrides.endDate ?? historyEndDate) || null,
        eventType: overrides.eventType ?? historyEventType,
      });

      if (!res.success) {
        setHistoryError(res.error || CUBICLE_HISTORY_LOAD_ERROR_MESSAGE);
        setCubicleHistory(null);
      } else {
        setCubicleHistory(res.data);
      }
    } catch (err) {
      console.error('❌ [AdminCubiclesPage] Error cargando historial del cubículo:', err);
      setHistoryError(CUBICLE_HISTORY_LOAD_ERROR_MESSAGE);
      setCubicleHistory(null);
    } finally {
      setHistoryLoading(false);
    }
  };

  const handleCloseCubicleHistory = () => {
    setHistoryModalOpen(false);
  };

  const handleOpenCubicleHistory = async (cubicleId, cubicleObj = null) => {
    const cleanId = cubicleId ? String(cubicleId).trim() : '';
    if (!cleanId) return;

    const resolvedCubicle =
      cubicleObj ||
      cubiculos.find((item) => String(item?.id || '').trim() === cleanId) ||
      { id: cleanId };

    setSelectedHistoryCubicle(resolvedCubicle);
    setHistoryCubiculoId(cleanId);
    setHistoryActiveTab('resumen');
    setCubicleHistory(null);
    setHistoryError(null);
    setHistoryModalOpen(true);
    await loadCubicleHistory(cleanId);
  };

  useEffect(() => {
    if (!historyModalOpen) return undefined;
    const onKeyDown = (e) => {
      if (e.key === 'Escape') {
        handleCloseCubicleHistory();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [historyModalOpen]);

  const loadData = async () => {
    setLoading(true);
    setError(null);
    try {
      const [cRes, rRes, bRes, fRes, mRes, abRes] = await Promise.all([
        getAllCubiclesAdmin(),
        getAllResourcesAdmin(),
        getBuildings(),
        getFloors(),
        getCubicleMaintenancesAdmin(),
        getCubicleAdminBlocksAdmin(),
      ]);

      if (cRes.success) setCubiculos(cRes.data);
      if (rRes.success) setResources(rRes.data);
      if (bRes.success) setBuildings(bRes.data);
      if (fRes.success) setFloors(fRes.data);
      if (mRes?.success) setMaintenances(mRes.data || []);
      if (abRes?.success) setAdminBlocks(abRes.data || []);
    } catch (err) {
      setError('Error al cargar datos de cubículos.');
    } finally {
      setLoading(false);
    }
  };

  const handleCreateMaintenance = async (e) => {
    e.preventDefault();
    setMaintError(null);
    setMaintSuccess(null);
    setMaintSubmitting(true);

    try {
      const res = await createCubicleMaintenanceAdmin({
        cubiculoId: maintForm.cubiculoId,
        startAt: maintForm.startAt,
        endAt: maintForm.endAt,
        motivo: maintForm.motivo,
        descripcion: maintForm.descripcion,
      });

      if (!res.success) {
        setMaintError(res.error);
      } else {
        setMaintSuccess('Mantenimiento programado correctamente.');
        setMaintForm({
          cubiculoId: '',
          startAt: '',
          endAt: '',
          motivo: '',
          descripcion: '',
        });
        await loadData();
      }
    } catch (err) {
      setMaintError(err.message || 'No fue posible programar el mantenimiento.');
    } finally {
      setMaintSubmitting(false);
    }
  };

  const handleCancelMaintenance = async (maintenanceId) => {
    setCancellingMaintId(maintenanceId);
    setMaintError(null);
    setMaintSuccess(null);

    try {
      const res = await cancelCubicleMaintenanceAdmin(maintenanceId);
      if (!res.success) {
        setMaintError(res.error);
      } else {
        setMaintSuccess('Mantenimiento cancelado correctamente.');
        await loadData();
      }
    } finally {
      setCancellingMaintId(null);
    }
  };

  const toggleBlockCubicleSelection = (cubId) => {
    setBlockForm((prev) => ({
      ...prev,
      cubiculoIds: prev.cubiculoIds.includes(cubId)
        ? prev.cubiculoIds.filter((id) => id !== cubId)
        : [...prev.cubiculoIds, cubId],
    }));
  };

  const handleCreateAdminBlock = async (e) => {
    e.preventDefault();
    setBlockError(null);
    setBlockSuccess(null);
    setBlockSubmitting(true);

    try {
      const res = await createCubicleAdminBlocksAdmin({
        cubiculoIds: blockForm.cubiculoIds,
        startAt: blockForm.startAt,
        endAt: blockForm.endAt,
        motivo: blockForm.motivo,
        descripcion: blockForm.descripcion,
      });

      if (!res.success) {
        setBlockError(res.error);
      } else {
        setBlockSuccess(
          `Bloqueo de horario registrado para ${res.createdCount || blockForm.cubiculoIds.length} cubículo(s).`
        );
        setBlockForm({
          cubiculoIds: [],
          startAt: '',
          endAt: '',
          motivo: 'Evento institucional',
          descripcion: '',
        });
        await loadData();
      }
    } catch (err) {
      setBlockError(err.message || 'No fue posible crear el bloqueo de horario.');
    } finally {
      setBlockSubmitting(false);
    }
  };

  const handleCancelAdminBlock = async (blockId) => {
    setCancellingBlockId(blockId);
    setBlockError(null);
    setBlockSuccess(null);

    try {
      const res = await cancelCubicleAdminBlockAdmin(blockId);
      if (!res.success) {
        setBlockError(res.error);
      } else {
        setBlockSuccess('Bloqueo de horario cancelado correctamente.');
        await loadData();
      }
    } finally {
      setCancellingBlockId(null);
    }
  };

  useEffect(() => {
    loadData();
  }, []);

  const openCreateModal = () => {
    setEditingCubicle(null);
    const defaultBuildingId = buildings[0]?.id || '';
    const matchingFloor = floors.find(
      (f) => !defaultBuildingId || f.building_id === defaultBuildingId
    );
    setFormData({
      nombre: '',
      codigo: '',
      capacidad: 4,
      estado: 'available',
      ubicacion: '',
      descripcion: '',
      area: '',
      building_id: defaultBuildingId,
      floor_id: matchingFloor?.id || '',
    });
    setSelectedResourceIds([]);
    setFormError(null);
    setModalOpen(true);
  };

  const openEditModal = (cubicle) => {
    setEditingCubicle(cubicle);
    setFormData({
      nombre: cubicle.nombre || '',
      codigo: cubicle.codigo || '',
      capacidad: cubicle.capacidad || 4,
      estado: cubicle.estado || 'available',
      ubicacion: cubicle.ubicacion || '',
      descripcion: cubicle.descripcion || '',
      area: cubicle.area || '',
      building_id: cubicle.building_id || '',
      floor_id: cubicle.floor_id || '',
    });

    const initialResIds = (cubicle.cubicle_resources || [])
      .map((cr) => cr.resource_id)
      .filter(Boolean);
    setSelectedResourceIds(initialResIds);
    setFormError(null);
    setModalOpen(true);
  };

  const handleFormSubmit = async (e) => {
    e.preventDefault();
    setFormError(null);

    if (!formData.nombre.trim()) {
      setFormError('El nombre del cubículo es obligatorio.');
      return;
    }

    if (!formData.codigo.trim()) {
      setFormError('El código del cubículo es obligatorio (ej: C-01).');
      return;
    }

    const cap = Number.parseInt(formData.capacidad, 10);
    if (Number.isNaN(cap) || cap < 1 || cap > 20) {
      setFormError('La capacidad debe ser un número entre 1 y 20.');
      return;
    }

    const selectedBuilding = buildings.find((b) => b.id === formData.building_id);
    const selectedFloor = floors.find((f) => f.id === formData.floor_id);
    const ValidFloorId =
      selectedFloor &&
      (!formData.building_id || selectedFloor.building_id === formData.building_id)
        ? selectedFloor.id
        : null;

    const computedUbicacion =
      formData.ubicacion?.trim() ||
      [
        selectedBuilding?.nombre,
        selectedFloor ? `Piso ${selectedFloor.numero} (${selectedFloor.nombre})` : null,
        formData.area?.trim() || null,
      ]
        .filter(Boolean)
        .join(' - ') ||
      'Biblioteca Central';

    const normalizedSubmission = {
      ...formData,
      nombre: formData.nombre.trim(),
      codigo: formData.codigo.trim().toUpperCase(),
      capacidad: cap,
      ubicacion: computedUbicacion,
      building_id: formData.building_id || null,
      floor_id: ValidFloorId,
    };

    setFormSubmitting(true);

    try {
      let res;
      if (editingCubicle) {
        res = await updateCubicleAdmin(
          editingCubicle.id,
          normalizedSubmission,
          selectedResourceIds
        );
      } else {
        res = await createCubicleAdmin(normalizedSubmission, selectedResourceIds);
      }

      if (res.success) {
        setModalOpen(false);
        await loadData();
      } else {
        setFormError(res.error || 'Error al guardar los datos del cubículo.');
      }
    } catch (err) {
      setFormError('Ocurrió una excepción al procesar la solicitud.');
    } finally {
      setFormSubmitting(false);
    }
  };

  const handleConfirmDelete = async () => {
    if (!deletingCubicle) return;
    setIsDeleting(true);
    setDeleteError(null);

    const res = await deleteCubicleAdmin(deletingCubicle.id);
    if (res.success) {
      setDeletingCubicle(null);
      await loadData();
    } else {
      setDeleteError(res.error || 'No se pudo eliminar el cubículo.');
    }
    setIsDeleting(false);
  };

  const handleQuickStatusChange = async (cubicle, newStatus) => {
    const res = await updateCubicleAdmin(cubicle.id, {
      ...cubicle,
      estado: newStatus,
    });
    if (res.success) {
      await loadData();
    } else {
      alert(res.error || 'Error al cambiar estado.');
    }
  };

  const toggleResourceSelection = (resId) => {
    setSelectedResourceIds((prev) =>
      prev.includes(resId) ? prev.filter((id) => id !== resId) : [...prev, resId]
    );
  };

  const renderBadge = (estado) => {
    const norm = (estado || '').toLowerCase().trim();
    if (norm === 'available' || norm === 'activo' || norm === 'disponible') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25">
          <span className="w-1.5 h-1.5 rounded-full bg-[#16A34A]"></span>
          <span>Disponible</span>
        </span>
      );
    }
    if (norm === 'maintenance' || norm === 'mantenimiento') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/25">
          <AlertTriangle className="w-3 h-3 text-[#D97706]" />
          <span>Mantenimiento</span>
        </span>
      );
    }
    if (norm === 'occupied' || norm === 'ocupado') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#2563EB]/10 text-[#2563EB] border border-[#2563EB]/25">
          <Clock className="w-3 h-3 text-[#2563EB]" />
          <span>Ocupado</span>
        </span>
      );
    }
    return (
      <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]">
        <XCircle className="w-3 h-3 text-[#6B7280]" />
        <span>Deshabilitado</span>
      </span>
    );
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Banner de Sección */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <DoorClosed className="w-6 h-6 text-[#1C22CF]" />
            <span>Gestión de Cubículos (CRUD)</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Administra los espacios universitarios, capacidades, equipamiento y estados operativos.
          </p>
        </div>

        <div className="flex items-center gap-3">
          <button
            onClick={openCreateModal}
            className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white text-xs font-semibold transition-colors shadow-sm"
          >
            <PlusCircle className="w-4 h-4" />
            <span>Nuevo Cubículo</span>
          </button>
          <button
            onClick={loadData}
            className="p-2.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] transition-colors"
            title="Recargar datos"
          >
            <RefreshCw className="w-4 h-4 text-[#1C22CF]" />
          </button>
        </div>
      </div>

      {loading && (
        <div className="text-center py-12 text-[#6B7280]">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p className="text-xs">Cargando inventario de cubículos...</p>
        </div>
      )}

      {!loading && error && (
        <div className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold">
          <p>{error}</p>
          <button onClick={loadData} className="mt-2 underline font-semibold text-[#1C22CF]">
            Reintentar
          </button>
        </div>
      )}

      {/* Tabla de Cubículos */}
      {!loading && !error && (
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] overflow-hidden shadow-sm">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs text-[#1F2937]">
              <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                <tr>
                  <th className="py-3.5 px-4">Código / Nombre</th>
                  <th className="py-3.5 px-4">Capacidad</th>
                  <th className="py-3.5 px-4">Ubicación y Área</th>
                  <th className="py-3.5 px-4">Recursos Asociados</th>
                  <th className="py-3.5 px-4">Estado</th>
                  <th className="py-3.5 px-4 text-right">Acciones</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#E2E6F0]">
                {cubiculos.map((c) => {
                  const buildingName = c.buildings?.nombre || 'Biblioteca Central';
                  const floorName = c.floors?.nombre || (c.floor_id ? `Piso ${c.floors?.numero || ''}` : 'Planta 1');
                  const resourcesList = (c.cubicle_resources || [])
                    .map((cr) => cr.resources?.nombre)
                    .filter(Boolean);

                  return (
                    <tr key={c.id} className="hover:bg-[#F7F8FC] transition-colors">
                      <td className="py-4 px-4">
                        <div className="flex items-center gap-2">
                          <span className="font-bold text-[#1F2937] text-sm">{c.nombre}</span>
                          {c.codigo && (
                            <span className="text-[10px] font-bold px-1.5 py-0.5 rounded bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                              {c.codigo}
                            </span>
                          )}
                        </div>
                        {c.descripcion && (
                          <p className="text-[11px] text-[#6B7280] truncate max-w-xs mt-0.5">
                            {c.descripcion}
                          </p>
                        )}
                      </td>

                      <td className="py-4 px-4 font-semibold text-[#1F2937]">
                        <span className="inline-flex items-center gap-1.5">
                          <Users className="w-3.5 h-3.5 text-[#1C22CF]" />
                          <span>{c.capacidad} estudiantes</span>
                        </span>
                      </td>

                      <td className="py-4 px-4">
                        <div className="text-[#1F2937] font-medium">
                          {buildingName} • {floorName}
                        </div>
                        {c.area && (
                          <div className="text-[11px] text-[#6B7280] flex items-center gap-1 mt-0.5">
                            <Layers className="w-3 h-3 text-[#6B7280]" />
                            <span>{c.area}</span>
                          </div>
                        )}
                      </td>

                      <td className="py-4 px-4">
                        {resourcesList.length === 0 ? (
                          <span className="text-[#6B7280] italic">Sin recursos</span>
                        ) : (
                          <div className="flex flex-wrap gap-1 max-w-xs">
                            {resourcesList.map((rName, idx) => (
                              <span
                                key={idx}
                                className="inline-block px-1.5 py-0.5 rounded bg-[#EEF1F8] text-[10px] font-medium text-[#070B75] border border-[#D9DEEA]"
                              >
                                {rName}
                              </span>
                            ))}
                          </div>
                        )}
                      </td>

                      <td className="py-4 px-4">
                        <div className="flex flex-col gap-1.5">
                          <div className="flex items-center gap-2">
                            <CubicleStatusBadge
                              physicalStatus={c.estado}
                              isOccupied={Boolean(c.isOccupied)}
                              occupiedUntil={c.occupiedUntil}
                              variant="dark"
                            />
                            <select
                              value={c.estado === 'occupied' ? 'available' : c.estado}
                              onChange={(e) => handleQuickStatusChange(c, e.target.value)}
                              className="text-[10px] bg-[#FFFFFF] border border-[#D9DEEA] rounded px-1.5 py-0.5 text-[#1F2937] focus:outline-none focus:ring-1 focus:ring-[#1C22CF]"
                              title="Cambio rápido de estado físico"
                            >
                              <option value="available">Disponible</option>
                              <option value="maintenance">En mantenimiento</option>
                              <option value="disabled">Deshabilitado</option>
                            </select>
                          </div>
                          {c.estado === 'available' && c.isOccupiedNow && (
                            <span className="text-[10px] text-[#6B7280]">
                              Físico: <strong className="text-[#16A34A]">Disponible</strong> • Uso actual:{' '}
                              <strong className="text-[#DC2626]">
                                Ocupado{c.occupiedUntil ? ` hasta ${c.occupiedUntil}` : ''}
                              </strong>
                            </span>
                          )}
                        </div>
                      </td>

                      <td className="py-4 px-4 text-right">
                        <div className="flex items-center justify-end gap-2">
                          <button
                            type="button"
                            data-testid={`btn-open-cubicle-history-${c.id}`}
                            onClick={() => handleOpenCubicleHistory(c.id, c)}
                            className="p-1.5 rounded-lg bg-[#D97706]/10 hover:bg-[#D97706]/20 text-[#D97706] border border-[#D97706]/25 transition-colors cursor-pointer"
                            title="Ver historial"
                            aria-label="Ver historial"
                          >
                            <History className="w-3.5 h-3.5" />
                          </button>
                          <button
                            type="button"
                            onClick={() => openEditModal(c)}
                            className="p-1.5 rounded-lg bg-[#1C22CF]/10 hover:bg-[#1C22CF]/20 text-[#1C22CF] border border-[#1C22CF]/20 transition-colors"
                            title="Editar cubículo"
                          >
                            <Pencil className="w-3.5 h-3.5" />
                          </button>
                          <button
                            type="button"
                            onClick={() => {
                              setDeletingCubicle(c);
                              setDeleteError(null);
                            }}
                            className="p-1.5 rounded-lg bg-[#DC2626]/10 hover:bg-[#DC2626]/20 text-[#DC2626] border border-[#DC2626]/25 transition-colors"
                            title="Eliminar cubículo"
                          >
                            <Trash2 className="w-3.5 h-3.5" />
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* SECCIÓN HU033: MANTENIMIENTO PROGRAMADO */}
      {!loading && !error && (
        <div
          data-testid="admin-maintenance-section"
          className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm space-y-5"
        >
          <div className="border-b border-[#E2E6F0] pb-4">
            <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
              <Wrench className="w-4 h-4 text-[#D97706]" />
              <span>Mantenimiento</span>
            </h2>
            <p className="text-xs text-[#6B7280] mt-0.5">
              Programa intervalos de mantenimiento por cubículo (America/El_Salvador). Si existen reservas activas en conflicto, el sistema informará para su gestión manual.
            </p>
          </div>

          {maintError && (
            <div
              data-testid="maintenance-form-error"
              className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold flex items-center gap-2"
            >
              <AlertTriangle className="w-4 h-4 flex-shrink-0" />
              <span>{maintError}</span>
            </div>
          )}

          {maintSuccess && (
            <div
              data-testid="maintenance-form-success"
              className="p-3 rounded-lg bg-[#16A34A]/10 border border-[#16A34A]/25 text-[#16A34A] text-xs font-semibold flex items-center gap-2"
            >
              <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
              <span>{maintSuccess}</span>
            </div>
          )}

          <form
            onSubmit={handleCreateMaintenance}
            className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-3 bg-[#EEF1F8] p-4 rounded-xl border border-[#D9DEEA] text-xs"
          >
            <div>
              <label
                htmlFor="maint-cubiculo"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Cubículo *
              </label>
              <select
                id="maint-cubiculo"
                name="cubiculoId"
                data-testid="maint-cubiculo-select"
                required
                value={maintForm.cubiculoId}
                onChange={(e) => setMaintForm({ ...maintForm, cubiculoId: e.target.value })}
                className="cbk-select w-full pl-3 py-2"
              >
                <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
                {cubiculos.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.nombre} ({c.codigo})
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label
                htmlFor="maint-start"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Inicio (El Salvador) *
              </label>
              <input
                id="maint-start"
                data-testid="maint-start-input"
                type="datetime-local"
                required
                value={maintForm.startAt}
                onChange={(e) => setMaintForm({ ...maintForm, startAt: e.target.value })}
                className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
              />
            </div>

            <div>
              <label
                htmlFor="maint-end"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Fin (El Salvador) *
              </label>
              <input
                id="maint-end"
                data-testid="maint-end-input"
                type="datetime-local"
                required
                value={maintForm.endAt}
                onChange={(e) => setMaintForm({ ...maintForm, endAt: e.target.value })}
                className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
              />
            </div>

            <div>
              <label
                htmlFor="maint-motivo"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Motivo *
              </label>
              <input
                id="maint-motivo"
                data-testid="maint-motivo-input"
                type="text"
                required
                placeholder="Ej: Reparación de aire acondicionado"
                value={maintForm.motivo}
                onChange={(e) => setMaintForm({ ...maintForm, motivo: e.target.value })}
                className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
              />
            </div>

            <div className="flex items-end">
              <button
                type="submit"
                data-testid="btn-create-maintenance"
                disabled={maintSubmitting}
                className="w-full px-4 py-2 rounded-lg bg-[#D97706] hover:opacity-90 text-white font-semibold inline-flex items-center justify-center gap-1.5 disabled:opacity-50"
              >
                {maintSubmitting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                <span>Programar mantenimiento</span>
              </button>
            </div>
          </form>

          {maintenances.length === 0 ? (
            <p className="text-xs text-[#6B7280] text-center py-4">
              No hay mantenimientos programados registrados.
            </p>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs text-[#1F2937]">
                <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                  <tr>
                    <th className="py-2.5 px-3">Cubículo</th>
                    <th className="py-2.5 px-3">Motivo</th>
                    <th className="py-2.5 px-3">Inicio / Fin</th>
                    <th className="py-2.5 px-3">Estado</th>
                    <th className="py-2.5 px-3 text-right">Acciones</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E6F0]">
                  {maintenances.map((m) => {
                    const cubLabel = m.cubiculos
                      ? `${m.cubiculos.nombre} (${m.cubiculos.codigo})`
                      : cubiculos.find((c) => c.id === m.cubiculo_id)?.nombre || m.cubiculo_id;
                    const eff = m.effective_status || m.status;
                    const canCancel = eff === 'scheduled' || eff === 'active';

                    return (
                      <tr key={m.id} className="hover:bg-[#F7F8FC]">
                        <td className="py-2.5 px-3 font-semibold text-[#1F2937]">{cubLabel}</td>
                        <td className="py-2.5 px-3">{m.motivo}</td>
                        <td className="py-2.5 px-3 text-[#6B7280]">
                          {m.start_at_sv || m.start_at} → {m.end_at_sv || m.end_at}
                        </td>
                        <td className="py-2.5 px-3">
                          <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                            {m.statusLabel || eff}
                          </span>
                        </td>
                        <td className="py-2.5 px-3 text-right">
                          {canCancel ? (
                            <button
                              type="button"
                              data-testid={`btn-cancel-maintenance-${m.id}`}
                              disabled={cancellingMaintId === m.id}
                              onClick={() => handleCancelMaintenance(m.id)}
                              className="px-2.5 py-1 rounded bg-[#DC2626]/10 hover:bg-[#DC2626]/20 text-[#DC2626] border border-[#DC2626]/25 text-[11px] font-semibold"
                            >
                              Cancelar
                            </button>
                          ) : (
                            <span className="text-[#6B7280]">—</span>
                          )}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}

      {/* SECCIÓN HU034: BLOQUEOS ADMINISTRATIVOS DE HORARIOS */}
      {!loading && !error && (
        <div
          data-testid="admin-schedule-blocks-section"
          className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm space-y-5"
        >
          <div className="border-b border-[#E2E6F0] pb-4">
            <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
              <ShieldAlert className="w-4 h-4 text-[#1C22CF]" />
              <span>Bloqueos de horario</span>
            </h2>
            <p className="text-xs text-[#6B7280] mt-0.5">
              Bloquea temporalmente horarios de uno o varios cubículos por eventos institucionales, cierres administrativos o actividades académicas.
            </p>
          </div>

          {blockError && (
            <div
              data-testid="admin-block-form-error"
              className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold flex items-center gap-2"
            >
              <AlertTriangle className="w-4 h-4 flex-shrink-0" />
              <span>{blockError}</span>
            </div>
          )}

          {blockSuccess && (
            <div
              data-testid="admin-block-form-success"
              className="p-3 rounded-lg bg-[#16A34A]/10 border border-[#16A34A]/25 text-[#16A34A] text-xs font-semibold flex items-center gap-2"
            >
              <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
              <span>{blockSuccess}</span>
            </div>
          )}

          <form
            onSubmit={handleCreateAdminBlock}
            className="space-y-4 bg-[#EEF1F8] p-4 rounded-xl border border-[#D9DEEA] text-xs"
          >
            <div>
              <span className="block text-[11px] font-semibold text-[#070B75] mb-2">
                Cubículos a bloquear (selección individual o múltiple) *
              </span>
              <div className="flex flex-wrap gap-2">
                {cubiculos.map((c) => {
                  const isSelected = blockForm.cubiculoIds.includes(c.id);
                  return (
                    <button
                      key={c.id}
                      type="button"
                      data-testid={`block-cubicle-chip-${c.id}`}
                      onClick={() => toggleBlockCubicleSelection(c.id)}
                      className={`px-3 py-1.5 rounded-lg border text-xs font-semibold transition-colors ${
                        isSelected
                          ? 'bg-[#1C22CF] border-[#1C22CF] text-white'
                          : 'bg-[#FFFFFF] border-[#D9DEEA] text-[#070B75] hover:bg-[#F7F8FC]'
                      }`}
                    >
                      {c.nombre} ({c.codigo})
                    </button>
                  );
                })}
              </div>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
              <div>
                <label
                  htmlFor="block-start"
                  className="block text-[11px] font-semibold text-[#070B75] mb-1"
                >
                  Inicio (El Salvador) *
                </label>
                <input
                  id="block-start"
                  data-testid="block-start-input"
                  type="datetime-local"
                  required
                  value={blockForm.startAt}
                  onChange={(e) => setBlockForm({ ...blockForm, startAt: e.target.value })}
                  className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>

              <div>
                <label
                  htmlFor="block-end"
                  className="block text-[11px] font-semibold text-[#070B75] mb-1"
                >
                  Fin (El Salvador) *
                </label>
                <input
                  id="block-end"
                  data-testid="block-end-input"
                  type="datetime-local"
                  required
                  value={blockForm.endAt}
                  onChange={(e) => setBlockForm({ ...blockForm, endAt: e.target.value })}
                  className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>

              <div>
                <label
                  htmlFor="block-motivo"
                  className="block text-[11px] font-semibold text-[#070B75] mb-1"
                >
                  Motivo administrativo *
                </label>
                <input
                  id="block-motivo"
                  data-testid="block-motivo-input"
                  type="text"
                  required
                  placeholder="Ej: Evento institucional / Cierre administrativo"
                  value={blockForm.motivo}
                  onChange={(e) => setBlockForm({ ...blockForm, motivo: e.target.value })}
                  className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>

              <div className="flex items-end">
                <button
                  type="submit"
                  data-testid="btn-create-admin-block"
                  disabled={blockSubmitting}
                  className="w-full px-4 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white font-semibold inline-flex items-center justify-center gap-1.5 disabled:opacity-50"
                >
                  {blockSubmitting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                  <Ban className="w-3.5 h-3.5" />
                  <span>Crear bloqueo de horario</span>
                </button>
              </div>
            </div>
          </form>

          {adminBlocks.length === 0 ? (
            <p className="text-xs text-[#6B7280] text-center py-4">
              No hay bloqueos administrativos de horario registrados.
            </p>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs text-[#1F2937]">
                <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                  <tr>
                    <th className="py-2.5 px-3">Cubículo</th>
                    <th className="py-2.5 px-3">Motivo</th>
                    <th className="py-2.5 px-3">Inicio / Fin</th>
                    <th className="py-2.5 px-3">Estado</th>
                    <th className="py-2.5 px-3 text-right">Acciones</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E6F0]">
                  {adminBlocks.map((b) => {
                    const cubLabel = b.cubiculos
                      ? `${b.cubiculos.nombre} (${b.cubiculos.codigo})`
                      : cubiculos.find((c) => c.id === b.cubiculo_id)?.nombre || b.cubiculo_id;
                    const isActive = b.status === 'active';

                    return (
                      <tr key={b.id} className="hover:bg-[#F7F8FC]">
                        <td className="py-2.5 px-3 font-semibold text-[#1F2937]">{cubLabel}</td>
                        <td className="py-2.5 px-3">{b.motivo}</td>
                        <td className="py-2.5 px-3 text-[#6B7280]">
                          {b.start_at_sv || b.start_at} → {b.end_at_sv || b.end_at}
                        </td>
                        <td className="py-2.5 px-3">
                          <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                            {b.statusLabel || b.status}
                          </span>
                        </td>
                        <td className="py-2.5 px-3 text-right">
                          {isActive ? (
                            <button
                              type="button"
                              data-testid={`btn-cancel-admin-block-${b.id}`}
                              disabled={cancellingBlockId === b.id}
                              onClick={() => handleCancelAdminBlock(b.id)}
                              className="px-2.5 py-1 rounded bg-[#DC2626]/10 hover:bg-[#DC2626]/20 text-[#DC2626] border border-[#DC2626]/25 text-[11px] font-semibold"
                            >
                              Cancelar
                            </button>
                          ) : (
                            <span className="text-[#6B7280]">—</span>
                          )}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}

      {/* SECCIÓN HU035: HISTORIAL COMPLETO DEL CUBÍCULO */}
      {!loading && !error && (
        <div
          data-testid="admin-cubicle-history-section"
          className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm space-y-5"
        >
          <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 border-b border-[#E2E6F0] pb-4">
            <div>
              <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <History className="w-4 h-4 text-[#1C22CF]" />
                <span>Historial</span>
              </h2>
              <p className="text-xs text-[#6B7280] mt-0.5">
                Consulta el historial completo de reservas, mantenimientos, bloqueos administrativos y auditoría de cada cubículo.
              </p>
            </div>
          </div>

          {/* Filtros de Historial (HU035.7) */}
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-3 bg-[#EEF1F8] p-4 rounded-xl border border-[#D9DEEA] text-xs">
            <div>
              <label
                htmlFor="history-cubicle-select"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Cubículo
              </label>
              <select
                id="history-cubicle-select"
                name="historyCubiculoId"
                data-testid="history-cubicle-select"
                value={historyCubiculoId}
                onChange={(e) => {
                  const newId = e.target.value;
                  setHistoryCubiculoId(newId);
                  const found = cubiculos.find((item) => item.id === newId) || null;
                  setSelectedHistoryCubicle(found);
                  loadCubicleHistory(newId);
                }}
                className="cbk-select w-full pl-3 py-2"
              >
                <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
                {cubiculos.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.nombre} ({c.codigo})
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label
                htmlFor="history-start-date"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Desde
              </label>
              <input
                id="history-start-date"
                data-testid="history-start-date"
                type="date"
                value={historyStartDate}
                onChange={(e) => setHistoryStartDate(e.target.value)}
                className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
              />
            </div>

            <div>
              <label
                htmlFor="history-end-date"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Hasta
              </label>
              <input
                id="history-end-date"
                data-testid="history-end-date"
                type="date"
                value={historyEndDate}
                onChange={(e) => setHistoryEndDate(e.target.value)}
                className="w-full px-3 py-2 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
              />
            </div>

            <div>
              <label
                htmlFor="history-event-type"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Tipo de evento
              </label>
              <select
                id="history-event-type"
                name="historyEventType"
                data-testid="history-event-type"
                value={historyEventType}
                onChange={(e) => {
                  const nextType = e.target.value;
                  setHistoryEventType(nextType);
                  if (historyCubiculoId) {
                    loadCubicleHistory(historyCubiculoId, { eventType: nextType });
                  }
                }}
                className="cbk-select w-full pl-3 py-2"
              >
                <option value={CUBICLE_HISTORY_EVENT_TYPES.ALL}>Todos los eventos</option>
                <option value={CUBICLE_HISTORY_EVENT_TYPES.RESERVATIONS}>Reservas</option>
                <option value={CUBICLE_HISTORY_EVENT_TYPES.MAINTENANCE}>Mantenimiento</option>
                <option value={CUBICLE_HISTORY_EVENT_TYPES.ADMIN_BLOCK}>Bloqueo administrativo</option>
                <option value={CUBICLE_HISTORY_EVENT_TYPES.INCIDENTS}>Incidencias</option>
                <option value={CUBICLE_HISTORY_EVENT_TYPES.ACTIVITY}>Actividad / Auditoría</option>
              </select>
            </div>

            <div className="flex items-end">
              <button
                type="button"
                data-testid="btn-query-cubicle-history"
                disabled={!historyCubiculoId || historyLoading}
                onClick={() => loadCubicleHistory(historyCubiculoId)}
                className="w-full px-4 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white font-semibold inline-flex items-center justify-center gap-1.5 disabled:opacity-50"
              >
                {historyLoading && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                <span>Consultar historial</span>
              </button>
            </div>
          </div>

          {!historyModalOpen && historyError && (
            <div
              data-testid="cubicle-history-error"
              className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold"
            >
              {historyError}
            </div>
          )}

          {!historyModalOpen && historyLoading ? (
            <div
              data-testid="cubicle-history-loading"
              className="py-6 text-center text-[#6B7280] text-xs flex items-center justify-center gap-2"
            >
              <Loader2 className="w-4 h-4 animate-spin text-[#1C22CF]" />
              <span>Cargando historial completo del cubículo...</span>
            </div>
          ) : !historyModalOpen && cubicleHistory ? (
            <div className="space-y-5">
              {/* Cabecera de información general del cubículo (HU035.1) */}
              <div
                data-testid="cubicle-history-general-info"
                className="p-4 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] flex flex-col md:flex-row md:items-center justify-between gap-4 text-xs"
              >
                <div className="space-y-1">
                  <div className="flex items-center gap-2">
                    <span className="text-sm font-bold text-[#070B75]">
                      {cubicleHistory.cubicle.nombre} ({cubicleHistory.cubicle.codigo})
                    </span>
                    <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                      Estado: {cubicleHistory.cubicle.estado}
                    </span>
                  </div>
                  <p className="text-[#6B7280]">
                    Ubicación: {cubicleHistory.cubicle.edificio} • {cubicleHistory.cubicle.piso} • Capacidad: {cubicleHistory.cubicle.capacidad} estudiantes
                  </p>
                </div>

                <div className="flex flex-wrap gap-1.5">
                  {(cubicleHistory.cubicle.resources || []).map((res) => (
                    <span
                      key={res.id || res.nombre}
                      className="px-2 py-0.5 rounded bg-[#1C22CF]/10 border border-[#1C22CF]/20 text-[#1C22CF] text-[11px] font-medium"
                    >
                      {res.nombre}
                    </span>
                  ))}
                </div>
              </div>

              {/* Métricas Resumen del Historial (HU035.6) */}
              <div className="grid grid-cols-2 sm:grid-cols-4 lg:grid-cols-7 gap-2.5 text-xs">
                <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0]">
                  <span className="text-[11px] text-[#6B7280] block">Total reservas</span>
                  <strong data-testid="hist-kpi-total-res" className="text-lg text-[#070B75]">
                    {cubicleHistory.summary.total_reservations}
                  </strong>
                </div>
                <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#16A34A]/25">
                  <span className="text-[11px] text-[#16A34A] block">Completadas</span>
                  <strong data-testid="hist-kpi-completed" className="text-lg text-[#070B75]">
                    {cubicleHistory.summary.completed}
                  </strong>
                </div>
                <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#DC2626]/25">
                  <span className="text-[11px] text-[#DC2626] block">Canceladas</span>
                  <strong data-testid="hist-kpi-cancelled" className="text-lg text-[#070B75]">
                    {cubicleHistory.summary.cancelled}
                  </strong>
                </div>
                <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#D97706]/25">
                  <span className="text-[11px] text-[#D97706] block">No-Show</span>
                  <strong data-testid="hist-kpi-noshow" className="text-lg text-[#070B75]">
                    {cubicleHistory.summary.no_show}
                  </strong>
                </div>
                <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#2563EB]/25">
                  <span className="text-[11px] text-[#2563EB] block">Horas reservadas</span>
                  <strong data-testid="hist-kpi-hours" className="text-lg text-[#070B75]">
                    {cubicleHistory.summary.reserved_hours} h
                  </strong>
                </div>
                <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#D97706]/25">
                  <span className="text-[11px] text-[#D97706] block">Mantenimientos</span>
                  <strong data-testid="hist-kpi-maint" className="text-lg text-[#070B75]">
                    {cubicleHistory.summary.maintenances_count}
                  </strong>
                </div>
                <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#1C22CF]/20">
                  <span className="text-[11px] text-[#1C22CF] block">Bloqueos admin</span>
                  <strong data-testid="hist-kpi-blocks" className="text-lg text-[#070B75]">
                    {cubicleHistory.summary.admin_blocks_count}
                  </strong>
                </div>
              </div>

              {/* Pestañas de navegación del historial (HU035.8) */}
              <div className="flex flex-wrap gap-2 border-b border-[#E2E6F0] pb-2">
                {[
                  { id: 'resumen', label: 'Resumen' },
                  { id: 'reservas', label: `Reservas (${cubicleHistory.reservations.length})` },
                  { id: 'mantenimiento', label: `Mantenimiento (${cubicleHistory.maintenances.length})` },
                  { id: 'bloqueos', label: `Bloqueos (${cubicleHistory.admin_blocks.length})` },
                  { id: 'incidencias', label: `Incidencias (${(cubicleHistory.incidents || []).length})` },
                  { id: 'actividad', label: `Actividad (${cubicleHistory.activity_logs.length})` },
                ].map((tab) => (
                  <button
                    key={tab.id}
                    type="button"
                    data-testid={`cubicle-history-tab-${tab.id}`}
                    onClick={() => setHistoryActiveTab(tab.id)}
                    className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-colors ${
                      historyActiveTab === tab.id
                        ? 'bg-[#1C22CF] text-white'
                        : 'bg-[#FFFFFF] text-[#070B75] hover:bg-[#EEF1F8] border border-[#D9DEEA]'
                    }`}
                  >
                    {tab.label}
                  </button>
                ))}
              </div>

              {cubicleHistory.isEmpty ? (
                <div
                  data-testid="cubicle-history-empty"
                  className="p-6 text-center text-[#6B7280] text-xs bg-[#F7F8FC] rounded-xl border border-[#E2E6F0]"
                >
                  {CUBICLE_HISTORY_EMPTY_MESSAGE}
                </div>
              ) : (
                <>
                  {(historyActiveTab === 'resumen' || historyActiveTab === 'reservas') &&
                    cubicleHistory.reservations.length > 0 && (
                      <div className="overflow-x-auto">
                        <table className="w-full text-left text-xs text-[#1F2937]">
                          <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase">
                            <tr>
                              <th className="py-2 px-3">Fecha / Horario</th>
                              <th className="py-2 px-3">Estudiante</th>
                              <th className="py-2 px-3">Estado</th>
                              <th className="py-2 px-3">Asistencia / No-Show</th>
                              <th className="py-2 px-3">Código</th>
                            </tr>
                          </thead>
                          <tbody className="divide-y divide-[#E2E6F0]">
                            {cubicleHistory.reservations.map((r) => (
                              <tr key={r.id} className="hover:bg-[#F7F8FC]">
                                <td className="py-2 px-3 font-semibold text-[#1F2937]">
                                  {r.fecha} ({r.hora_inicio} - {r.hora_fin})
                                </td>
                                <td className="py-2 px-3">
                                  {r.student_name} {r.student_codigo ? `(${r.student_codigo})` : ''}
                                </td>
                                <td className="py-2 px-3">
                                  <div className="font-medium text-[#070B75]">{r.estado}</div>
                                  {r.estado === 'cancelled' && (
                                    <div className="text-[11px] text-[#DC2626] mt-0.5">
                                      <span>{r.cancelled_by_label || 'Cancelada'}</span>
                                      {r.cancellation_reason_label && (
                                        <span className="block text-[#1F2937]">
                                          Motivo: {r.cancellation_reason_label}
                                        </span>
                                      )}
                                      {r.cancellation_note && (
                                        <span className="block text-[#6B7280] italic">
                                          Nota: "{r.cancellation_note}"
                                        </span>
                                      )}
                                    </div>
                                  )}
                                </td>
                                <td className="py-2 px-3">
                                  {r.is_no_show
                                    ? 'No-Show'
                                    : r.checked_out_at
                                    ? 'Check-in y Check-out'
                                    : r.checked_in_at
                                    ? 'Check-in registrado'
                                    : 'Sin marca'}
                                </td>
                                <td className="py-2 px-3 font-mono text-[11px] text-[#070B75]">
                                  {r.codigo_validacion || '—'}
                                </td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    )}

                  {(historyActiveTab === 'resumen' || historyActiveTab === 'mantenimiento') &&
                    cubicleHistory.maintenances.length > 0 && (
                      <div className="space-y-2 text-xs">
                        <h4 className="font-bold text-[#D97706] uppercase text-[11px]">
                          Historial de Mantenimientos (HU033)
                        </h4>
                        {cubicleHistory.maintenances.map((m) => (
                          <div
                            key={m.id}
                            className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                          >
                            <div>
                              <strong className="text-[#1F2937]">{m.motivo}</strong>
                              <span className="text-[#6B7280] block text-[11px]">
                                {m.start_at_sv || m.start_at} → {m.end_at_sv || m.end_at}
                              </span>
                            </div>
                            <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                              {m.statusLabel || m.effective_status}
                            </span>
                          </div>
                        ))}
                      </div>
                    )}

                  {(historyActiveTab === 'resumen' || historyActiveTab === 'bloqueos') &&
                    cubicleHistory.admin_blocks.length > 0 && (
                      <div className="space-y-2 text-xs">
                        <h4 className="font-bold text-[#1C22CF] uppercase text-[11px]">
                          Historial de Bloqueos Administrativos (HU034)
                        </h4>
                        {cubicleHistory.admin_blocks.map((b) => (
                          <div
                            key={b.id}
                            className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                          >
                            <div>
                              <strong className="text-[#1F2937]">{b.motivo}</strong>
                              <span className="text-[#6B7280] block text-[11px]">
                                {b.start_at_sv || b.start_at} → {b.end_at_sv || b.end_at}
                              </span>
                            </div>
                            <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                              {b.statusLabel || b.status}
                            </span>
                          </div>
                        ))}
                      </div>
                    )}

                  {(historyActiveTab === 'resumen' || historyActiveTab === 'incidencias') &&
                    Array.isArray(cubicleHistory.incidents) &&
                    cubicleHistory.incidents.length > 0 && (
                      <div data-testid="cubicle-history-incidents-section" className="space-y-2 text-xs">
                        <h4 className="font-bold text-[#DC2626] uppercase text-[11px]">
                          Historial de Incidencias Reportadas (HU039)
                        </h4>
                        {cubicleHistory.incidents.map((inc) => (
                          <div
                            key={inc.id}
                            className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                          >
                            <div>
                              <strong className="text-[#1F2937]">
                                {inc.titulo} ({inc.tipo_label})
                              </strong>
                              <span className="text-[#6B7280] block text-[11px]">
                                Reportada: {inc.created_at_sv || inc.created_at} • Prioridad: {inc.prioridad_label}
                              </span>
                            </div>
                            <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                              {inc.status_label || inc.status}
                            </span>
                          </div>
                        ))}
                      </div>
                    )}

                  {(historyActiveTab === 'resumen' || historyActiveTab === 'actividad') &&
                    cubicleHistory.activity_logs.length > 0 && (
                      <div className="space-y-2 text-xs">
                        <h4 className="font-bold text-[#2563EB] uppercase text-[11px]">
                          Actividad y Auditoría Relacionada (HU016)
                        </h4>
                        {cubicleHistory.activity_logs.map((al) => (
                          <div
                            key={al.id}
                            className="p-2.5 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                          >
                            <div>
                              <span className="font-semibold text-[#070B75]">{al.accion}</span>
                              <p className="text-[11px] text-[#6B7280]">{al.description}</p>
                            </div>
                            <span className="text-[11px] text-[#6B7280]">
                              {al.created_at_sv || al.created_at}
                            </span>
                          </div>
                        ))}
                      </div>
                    )}
                </>
              )}
            </div>
          ) : null}
        </div>
      )}

      {/* MODAL HU035: HISTORIAL COMPLETO DEL CUBÍCULO */}
      {historyModalOpen && historyCubiculoId && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Historial del cubículo"
          data-testid="admin-cubicle-history-modal"
          onClick={handleCloseCubicleHistory}
          className="fixed inset-0 z-50 flex items-center justify-center p-3 sm:p-6 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn"
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] max-w-5xl w-full max-h-[90vh] overflow-y-auto p-5 sm:p-6 shadow-2xl space-y-5"
          >
            <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-4 sticky top-0 bg-[#FFFFFF] z-10">
              <div>
                <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                  <History className="w-4 h-4 text-[#1C22CF]" />
                  <span>Historial del cubículo</span>
                </h2>
                <p className="text-xs text-[#6B7280] mt-0.5">
                  Cubículo:{' '}
                  <strong className="text-[#070B75]">
                    {cubicleHistory?.cubicle?.codigo ||
                      selectedHistoryCubicle?.codigo ||
                      cubicleHistory?.cubicle?.nombre ||
                      selectedHistoryCubicle?.nombre ||
                      historyCubiculoId}
                  </strong>{' '}
                  • Ubicación:{' '}
                  {cubicleHistory?.cubicle?.edificio ||
                    selectedHistoryCubicle?.buildings?.nombre ||
                    selectedHistoryCubicle?.ubicacion ||
                    'Biblioteca Central'}
                </p>
              </div>
              <button
                type="button"
                data-testid="btn-close-cubicle-history-modal"
                onClick={handleCloseCubicleHistory}
                className="p-1.5 rounded-lg bg-[#EEF1F8] hover:bg-[#D9DEEA]/60 text-[#070B75] border border-[#D9DEEA] transition-colors"
                title="Cerrar historial"
                aria-label="Cerrar historial"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            {historyError && (
              <div
                data-testid="cubicle-history-error"
                className="p-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold flex items-center justify-between gap-3"
              >
                <span>{historyError}</span>
                <button
                  type="button"
                  onClick={() => loadCubicleHistory(historyCubiculoId)}
                  className="px-2.5 py-1 rounded bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-[11px] font-semibold"
                >
                  Reintentar
                </button>
              </div>
            )}

            {historyLoading ? (
              <div
                data-testid="cubicle-history-loading"
                className="py-10 text-center text-[#6B7280] text-xs flex items-center justify-center gap-2"
              >
                <Loader2 className="w-4 h-4 animate-spin text-[#1C22CF]" />
                <span>Cargando historial completo del cubículo...</span>
              </div>
            ) : cubicleHistory ? (
              <div className="space-y-5">
                {/* Cabecera de información general del cubículo (HU035.1) */}
                <div
                  data-testid="cubicle-history-general-info"
                  className="p-4 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] flex flex-col md:flex-row md:items-center justify-between gap-4 text-xs"
                >
                  <div className="space-y-1">
                    <div className="flex items-center gap-2">
                      <span className="text-sm font-bold text-[#070B75]">
                        {cubicleHistory.cubicle.nombre} ({cubicleHistory.cubicle.codigo})
                      </span>
                      <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                        Estado: {cubicleHistory.cubicle.estado}
                      </span>
                    </div>
                    <p className="text-[#6B7280]">
                      Ubicación: {cubicleHistory.cubicle.edificio} • {cubicleHistory.cubicle.piso} • Capacidad: {cubicleHistory.cubicle.capacidad} estudiantes
                    </p>
                  </div>

                  <div className="flex flex-wrap gap-1.5">
                    {(cubicleHistory.cubicle.resources || []).map((res) => (
                      <span
                        key={res.id || res.nombre}
                        className="px-2 py-0.5 rounded bg-[#1C22CF]/10 border border-[#1C22CF]/20 text-[#1C22CF] text-[11px] font-medium"
                      >
                        {res.nombre}
                      </span>
                    ))}
                  </div>
                </div>

                {/* Métricas Resumen del Historial (HU035.6) */}
                <div className="grid grid-cols-2 sm:grid-cols-4 lg:grid-cols-7 gap-2.5 text-xs">
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0]">
                    <span className="text-[11px] text-[#6B7280] block">Total reservas</span>
                    <strong data-testid="hist-kpi-total-res" className="text-lg text-[#070B75]">
                      {cubicleHistory.summary.total_reservations}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#16A34A]/25">
                    <span className="text-[11px] text-[#16A34A] block">Completadas</span>
                    <strong data-testid="hist-kpi-completed" className="text-lg text-[#070B75]">
                      {cubicleHistory.summary.completed}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#DC2626]/25">
                    <span className="text-[11px] text-[#DC2626] block">Canceladas</span>
                    <strong data-testid="hist-kpi-cancelled" className="text-lg text-[#070B75]">
                      {cubicleHistory.summary.cancelled}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#D97706]/25">
                    <span className="text-[11px] text-[#D97706] block">No-Show</span>
                    <strong data-testid="hist-kpi-noshow" className="text-lg text-[#070B75]">
                      {cubicleHistory.summary.no_show}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#2563EB]/25">
                    <span className="text-[11px] text-[#2563EB] block">Horas reservadas</span>
                    <strong data-testid="hist-kpi-hours" className="text-lg text-[#070B75]">
                      {cubicleHistory.summary.reserved_hours} h
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#D97706]/25">
                    <span className="text-[11px] text-[#D97706] block">Mantenimientos</span>
                    <strong data-testid="hist-kpi-maint" className="text-lg text-[#070B75]">
                      {cubicleHistory.summary.maintenances_count}
                    </strong>
                  </div>
                  <div className="p-3 rounded-xl bg-[#F7F8FC] border border-[#1C22CF]/20">
                    <span className="text-[11px] text-[#1C22CF] block">Bloqueos admin</span>
                    <strong data-testid="hist-kpi-blocks" className="text-lg text-[#070B75]">
                      {cubicleHistory.summary.admin_blocks_count}
                    </strong>
                  </div>
                </div>

                {/* Pestañas de navegación del historial (HU035.8) */}
                <div className="flex flex-wrap gap-2 border-b border-[#E2E6F0] pb-2">
                  {[
                    { id: 'resumen', label: 'Resumen' },
                    { id: 'reservas', label: `Reservas (${cubicleHistory.reservations.length})` },
                    { id: 'mantenimiento', label: `Mantenimiento (${cubicleHistory.maintenances.length})` },
                    { id: 'bloqueos', label: `Bloqueos (${cubicleHistory.admin_blocks.length})` },
                    { id: 'incidencias', label: `Incidencias (${(cubicleHistory.incidents || []).length})` },
                    { id: 'actividad', label: `Actividad (${cubicleHistory.activity_logs.length})` },
                  ].map((tab) => (
                    <button
                      key={tab.id}
                      type="button"
                      data-testid={`cubicle-history-tab-${tab.id}`}
                      onClick={() => setHistoryActiveTab(tab.id)}
                      className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-colors ${
                        historyActiveTab === tab.id
                          ? 'bg-[#1C22CF] text-white'
                          : 'bg-[#FFFFFF] text-[#070B75] hover:bg-[#EEF1F8] border border-[#D9DEEA]'
                      }`}
                    >
                      {tab.label}
                    </button>
                  ))}
                </div>

                {cubicleHistory.isEmpty ? (
                  <div
                    data-testid="cubicle-history-empty"
                    className="p-6 text-center text-[#6B7280] text-xs bg-[#F7F8FC] rounded-xl border border-[#E2E6F0]"
                  >
                    {CUBICLE_HISTORY_EMPTY_MESSAGE}
                  </div>
                ) : (
                  <>
                    {(historyActiveTab === 'resumen' || historyActiveTab === 'reservas') &&
                      cubicleHistory.reservations.length > 0 && (
                        <div className="overflow-x-auto">
                          <table className="w-full text-left text-xs text-[#1F2937]">
                            <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase">
                              <tr>
                                <th className="py-2 px-3">Fecha / Horario</th>
                                <th className="py-2 px-3">Estudiante</th>
                                <th className="py-2 px-3">Estado</th>
                                <th className="py-2 px-3">Asistencia / No-Show</th>
                                <th className="py-2 px-3">Código</th>
                              </tr>
                            </thead>
                            <tbody className="divide-y divide-[#E2E6F0]">
                              {cubicleHistory.reservations.map((r) => (
                                <tr key={r.id} className="hover:bg-[#F7F8FC]">
                                  <td className="py-2 px-3 font-semibold text-[#1F2937]">
                                    {r.fecha} ({r.hora_inicio} - {r.hora_fin})
                                  </td>
                                  <td className="py-2 px-3">
                                    {r.student_name} {r.student_codigo ? `(${r.student_codigo})` : ''}
                                  </td>
                                  <td className="py-2 px-3">
                                    <div className="font-medium text-[#070B75]">{r.estado}</div>
                                    {r.estado === 'cancelled' && (
                                      <div className="text-[11px] text-[#DC2626] mt-0.5">
                                        <span>{r.cancelled_by_label || 'Cancelada'}</span>
                                        {r.cancellation_reason_label && (
                                          <span className="block text-[#1F2937]">
                                            Motivo: {r.cancellation_reason_label}
                                          </span>
                                        )}
                                        {r.cancellation_note && (
                                          <span className="block text-[#6B7280] italic">
                                            Nota: "{r.cancellation_note}"
                                          </span>
                                        )}
                                      </div>
                                    )}
                                  </td>
                                  <td className="py-2 px-3">
                                    {r.is_no_show
                                      ? 'No-Show'
                                      : r.checked_out_at
                                      ? 'Check-in y Check-out'
                                      : r.checked_in_at
                                      ? 'Check-in registrado'
                                      : 'Sin marca'}
                                  </td>
                                  <td className="py-2 px-3 font-mono text-[11px] text-[#070B75]">
                                    {r.codigo_validacion || '—'}
                                  </td>
                                </tr>
                              ))}
                            </tbody>
                          </table>
                        </div>
                      )}

                    {(historyActiveTab === 'resumen' || historyActiveTab === 'mantenimiento') &&
                      cubicleHistory.maintenances.length > 0 && (
                        <div className="space-y-2 text-xs">
                          <h4 className="font-bold text-[#D97706] uppercase text-[11px]">
                            Historial de Mantenimientos (HU033)
                          </h4>
                          {cubicleHistory.maintenances.map((m) => (
                            <div
                              key={m.id}
                              className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                            >
                              <div>
                                <strong className="text-[#1F2937]">{m.motivo}</strong>
                                <span className="text-[#6B7280] block text-[11px]">
                                  {m.start_at_sv || m.start_at} → {m.end_at_sv || m.end_at}
                                </span>
                              </div>
                              <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                                {m.statusLabel || m.effective_status}
                              </span>
                            </div>
                          ))}
                        </div>
                      )}

                    {(historyActiveTab === 'resumen' || historyActiveTab === 'bloqueos') &&
                      cubicleHistory.admin_blocks.length > 0 && (
                        <div className="space-y-2 text-xs">
                          <h4 className="font-bold text-[#1C22CF] uppercase text-[11px]">
                            Historial de Bloqueos Administrativos (HU034)
                          </h4>
                          {cubicleHistory.admin_blocks.map((b) => (
                            <div
                              key={b.id}
                              className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                            >
                              <div>
                                <strong className="text-[#1F2937]">{b.motivo}</strong>
                                <span className="text-[#6B7280] block text-[11px]">
                                  {b.start_at_sv || b.start_at} → {b.end_at_sv || b.end_at}
                                </span>
                              </div>
                              <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                                {b.statusLabel || b.status}
                              </span>
                            </div>
                          ))}
                        </div>
                      )}

                    {(historyActiveTab === 'resumen' || historyActiveTab === 'incidencias') &&
                      Array.isArray(cubicleHistory.incidents) &&
                      cubicleHistory.incidents.length > 0 && (
                        <div data-testid="cubicle-history-incidents-section" className="space-y-2 text-xs">
                          <h4 className="font-bold text-[#DC2626] uppercase text-[11px]">
                            Historial de Incidencias Reportadas (HU039)
                          </h4>
                          {cubicleHistory.incidents.map((inc) => (
                            <div
                              key={inc.id}
                              className="p-3 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                            >
                              <div>
                                <strong className="text-[#1F2937]">
                                  {inc.titulo} ({inc.tipo_label})
                                </strong>
                                <span className="text-[#6B7280] block text-[11px]">
                                  Reportada: {inc.created_at_sv || inc.created_at} • Prioridad: {inc.prioridad_label}
                                </span>
                              </div>
                              <span className="px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[#070B75] font-semibold">
                                {inc.status_label || inc.status}
                              </span>
                            </div>
                          ))}
                        </div>
                      )}

                    {(historyActiveTab === 'resumen' || historyActiveTab === 'actividad') &&
                      cubicleHistory.activity_logs.length > 0 && (
                        <div className="space-y-2 text-xs">
                          <h4 className="font-bold text-[#2563EB] uppercase text-[11px]">
                            Actividad y Auditoría Relacionada (HU016)
                          </h4>
                          {cubicleHistory.activity_logs.map((al) => (
                            <div
                              key={al.id}
                              className="p-2.5 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0] flex items-center justify-between"
                            >
                              <div>
                                <span className="font-semibold text-[#070B75]">{al.accion}</span>
                                <p className="text-[11px] text-[#6B7280]">{al.description}</p>
                              </div>
                              <span className="text-[11px] text-[#6B7280]">
                                {al.created_at_sv || al.created_at}
                              </span>
                            </div>
                          ))}
                        </div>
                      )}
                  </>
                )}
              </div>
            ) : null}
          </div>
        </div>
      )}

      {/* Modal de Crear / Editar Cubículo */}
      {modalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn">
          <div className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-2xl max-w-lg w-full max-h-[90vh] overflow-y-auto p-6 space-y-4 shadow-2xl">
            <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-3">
              <h3 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <DoorClosed className="w-5 h-5 text-[#1C22CF]" />
                <span>{editingCubicle ? 'Editar Cubículo' : 'Crear Nuevo Cubículo'}</span>
              </h3>
              <button
                type="button"
                onClick={() => setModalOpen(false)}
                className="text-[#6B7280] hover:text-[#070B75] p-1"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {formError && (
              <div className="p-3 bg-[#DC2626]/10 border border-[#DC2626]/25 rounded-lg text-[#DC2626] text-xs font-medium flex items-center gap-2">
                <AlertTriangle className="w-4 h-4 flex-shrink-0" />
                <span>{formError}</span>
              </div>
            )}

            <form onSubmit={handleFormSubmit} className="space-y-4 text-xs">
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label
                    htmlFor="cubicle-nombre-input"
                    className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
                  >
                    Nombre del Cubículo *
                  </label>
                  <input
                    id="cubicle-nombre-input"
                    name="nombre"
                    type="text"
                    required
                    placeholder="Ej: Cubículo 05"
                    value={formData.nombre}
                    onChange={(e) => setFormData({ ...formData, nombre: e.target.value })}
                    className="w-full bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg px-3 py-2 text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                  />
                </div>

                <div>
                  <label
                    htmlFor="cubicle-codigo-input"
                    className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
                  >
                    Código Identificador *
                  </label>
                  <input
                    id="cubicle-codigo-input"
                    name="codigo"
                    type="text"
                    required
                    placeholder="Ej: C-05"
                    value={formData.codigo}
                    onChange={(e) => setFormData({ ...formData, codigo: e.target.value })}
                    className="w-full bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg px-3 py-2 text-[#1F2937] uppercase focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                  />
                </div>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label
                    htmlFor="cubicle-capacidad-select"
                    className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
                  >
                    Capacidad Máxima *
                  </label>
                  <select
                    id="cubicle-capacidad-select"
                    name="capacidad"
                    data-testid="admin-cubicle-capacity-select"
                    required
                    value={String(formData.capacidad)}
                    onChange={(e) => setFormData({ ...formData, capacidad: e.target.value })}
                    className="cbk-select w-full pl-3 py-2"
                  >
                    {buildStudentCountOptions(20).map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.label}
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label
                    htmlFor="cubicle-estado-select"
                    className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
                  >
                    Estado Operativo
                  </label>
                  <select
                    id="cubicle-estado-select"
                    name="estado"
                    value={formData.estado === 'occupied' ? 'available' : formData.estado}
                    onChange={(e) => setFormData({ ...formData, estado: e.target.value })}
                    className="cbk-select w-full pl-3 py-2"
                  >
                    <option value="available">Disponible</option>
                    <option value="maintenance">En mantenimiento</option>
                    <option value="disabled">Deshabilitado</option>
                  </select>
                </div>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label
                    htmlFor="cubicle-building-select"
                    className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
                  >
                    Edificio
                  </label>
                  <select
                    id="cubicle-building-select"
                    name="building_id"
                    data-testid="admin-cubicle-building-select"
                    value={formData.building_id}
                    onChange={(e) => {
                      const nextBuildingId = e.target.value;
                      const currentFloorValid =
                        Boolean(nextBuildingId) &&
                        floors.some(
                          (f) => f.id === formData.floor_id && f.building_id === nextBuildingId
                        );
                      const firstFloorForNext = nextBuildingId
                        ? floors.find((f) => f.building_id === nextBuildingId)?.id || ''
                        : '';
                      setFormData({
                        ...formData,
                        building_id: nextBuildingId,
                        floor_id: currentFloorValid ? formData.floor_id : firstFloorForNext,
                      });
                    }}
                    className="cbk-select w-full pl-3 py-2"
                  >
                    <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
                    {buildings.map((b) => (
                      <option key={b.id} value={b.id}>
                        {b.nombre}
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label
                    htmlFor="cubicle-floor-select"
                    className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1"
                  >
                    Piso
                  </label>
                  <select
                    id="cubicle-floor-select"
                    name="floor_id"
                    data-testid="admin-cubicle-floor-select"
                    disabled={!formData.building_id && buildings.length > 0}
                    value={formData.floor_id}
                    onChange={(e) => setFormData({ ...formData, floor_id: e.target.value })}
                    className="cbk-select w-full pl-3 py-2"
                  >
                    <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
                    {floors
                      .filter((f) =>
                        buildings.length > 0
                          ? Boolean(formData.building_id) && f.building_id === formData.building_id
                          : true
                      )
                      .map((f) => (
                        <option key={f.id} value={f.id}>
                          Piso {f.numero} ({f.nombre})
                        </option>
                      ))}
                  </select>
                </div>
              </div>

              <div>
                <label className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1">
                  Área o Sección Interna
                </label>
                <input
                  type="text"
                  placeholder="Ej: Ala Este, Sala Silenciosa, Mediateca"
                  value={formData.area}
                  onChange={(e) => setFormData({ ...formData, area: e.target.value })}
                  className="w-full bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg px-3 py-2 text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>

              <div>
                <label className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1">
                  Descripción
                </label>
                <textarea
                  rows="2"
                  placeholder="Detalles sobre el cubículo, mobiliario o condiciones de uso..."
                  value={formData.descripcion}
                  onChange={(e) => setFormData({ ...formData, descripcion: e.target.value })}
                  className="w-full bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg px-3 py-2 text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>

              {/* Asignación de Recursos (HU029.9) */}
              <div
                data-testid="admin-cubicle-resources-section"
                className="pt-2 border-t border-[#E2E6F0]"
              >
                <label className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-2">
                  Recursos y equipamiento
                </label>
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                  {resources.map((res) => {
                    const isChecked = selectedResourceIds.includes(res.id);
                    return (
                      <button
                        key={res.id}
                        type="button"
                        role="checkbox"
                        aria-checked={isChecked}
                        data-testid={`admin-cubicle-resource-checkbox-${res.id}`}
                        onClick={() => toggleResourceSelection(res.id)}
                        className={`p-2 rounded-lg border text-left transition-colors flex items-center justify-between gap-2 focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/25 ${
                          isChecked
                            ? 'bg-[#1C22CF]/10 border-[#1C22CF] text-[#1C22CF] font-semibold'
                            : 'bg-[#FFFFFF] border-[#D9DEEA] text-[#1F2937] hover:bg-[#F7F8FC]'
                        }`}
                      >
                        <span className="inline-flex items-center gap-2 min-w-0">
                          {isChecked ? (
                            <CheckSquare className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
                          ) : (
                            <Square className="w-3.5 h-3.5 text-[#6B7280] flex-shrink-0" />
                          )}
                          <span className="truncate">{res.nombre}</span>
                        </span>
                      </button>
                    );
                  })}
                </div>
              </div>

              <div className="pt-4 border-t border-[#E2E6F0] flex items-center justify-end gap-3">
                <button
                  type="button"
                  onClick={() => setModalOpen(false)}
                  className="px-4 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] font-semibold"
                >
                  Cancelar
                </button>
                <button
                  type="submit"
                  disabled={formSubmitting}
                  className="px-5 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white font-semibold inline-flex items-center gap-2 disabled:opacity-50"
                >
                  {formSubmitting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                  <span>{editingCubicle ? 'Guardar Cambios' : 'Crear Cubículo'}</span>
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal de Confirmación de Eliminación */}
      {deletingCubicle && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn">
          <div className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-2xl max-w-md w-full p-6 space-y-4 shadow-2xl">
            <div className="flex items-start justify-between">
              <div className="w-10 h-10 rounded-full bg-[#DC2626]/10 text-[#DC2626] flex items-center justify-center flex-shrink-0">
                <Trash2 className="w-5 h-5" />
              </div>
              <button
                type="button"
                onClick={() => setDeletingCubicle(null)}
                className="text-[#6B7280] hover:text-[#070B75] p-1"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            <div>
              <h3 className="text-base font-bold text-[#070B75]">
                ¿Eliminar {deletingCubicle.nombre}?
              </h3>
              <p className="text-xs text-[#6B7280] mt-1 leading-relaxed">
                Esta acción eliminará el cubículo del catálogo. Si cuenta con reservas activas a futuro, el sistema protegerá la integridad de los datos impidiendo el borrado.
              </p>
            </div>

            {deleteError && (
              <div className="p-3 bg-[#DC2626]/10 border border-[#DC2626]/25 rounded-lg text-[#DC2626] text-xs font-medium flex items-center gap-2">
                <AlertTriangle className="w-4 h-4 flex-shrink-0" />
                <span>{deleteError}</span>
              </div>
            )}

            <div className="flex items-center justify-end gap-3 pt-2">
              <button
                type="button"
                disabled={isDeleting}
                onClick={() => setDeletingCubicle(null)}
                className="px-4 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold"
              >
                Cancelar
              </button>
              <button
                type="button"
                disabled={isDeleting}
                onClick={handleConfirmDelete}
                className="inline-flex items-center gap-2 px-4 py-2 rounded-lg bg-[#DC2626] hover:opacity-90 text-white text-xs font-semibold disabled:opacity-50"
              >
                {isDeleting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                <span>Confirmar Eliminación</span>
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
