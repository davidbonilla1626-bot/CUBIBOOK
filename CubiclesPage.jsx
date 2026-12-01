import React, { useState, useEffect } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import {
  getCubiculos,
  getBuildings,
  getFloors,
  getResources,
  isCubiculoAvailable,
  extractActiveCubicleResources,
  EMPTY_RESOURCES_FILTER_MESSAGE,
} from '../services/cubiculosService';
import { isIntervalCoveringCurrentMoment } from '../services/realtimeAvailabilityService';
import {
  getMyFavoriteCubicles,
  toggleFavoriteCubicle,
} from '../services/favoritesService';
import { createIncident } from '../services/incidentsService';
import CubicleStatusBadge from '../components/CubicleStatusBadge';
import IncidentReportModal from '../components/IncidentReportModal';
import {
  Grid3X3,
  MapPin,
  Users,
  CalendarPlus,
  AlertCircle,
  Loader2,
  RefreshCw,
  DoorClosed,
  AlertTriangle,
  XCircle,
  CheckCircle2,
  Calendar,
  Clock,
  Filter,
  Tv,
  Presentation,
  Wind,
  Zap,
  Monitor,
  Sparkles,
  Building,
  Layers,
  RotateCcw,
  Star,
  Square,
  CheckSquare
} from 'lucide-react';

// Horarios operativos dinámicos desde HU040 system_settings
import {
  DEFAULT_LIBRARY_OPERATING_HOURS,
  OPERATING_HOURS_UPDATED_EVENT,
  getLibraryOperatingHoursPolicy,
  buildOperatingTimeOptions,
  validateLibraryOperatingHours,
} from '../services/systemSettingsService';

// Helper para renderizar iconos de recursos de forma segura
function renderResourceIcon(iconName) {
  const norm = (iconName || '').toLowerCase();
  if (norm.includes('tv')) return <Tv className="w-3.5 h-3.5" />;
  if (norm.includes('presentation') || norm.includes('pizarra')) return <Presentation className="w-3.5 h-3.5" />;
  if (norm.includes('wind') || norm.includes('aire')) return <Wind className="w-3.5 h-3.5" />;
  if (norm.includes('zap') || norm.includes('toma') || norm.includes('corriente')) return <Zap className="w-3.5 h-3.5" />;
  if (norm.includes('monitor') || norm.includes('compu')) return <Monitor className="w-3.5 h-3.5" />;
  return <Sparkles className="w-3.5 h-3.5" />;
}

export default function CubiclesPage() {
  const { user } = useAuth();
  const [cubiculos, setCubiculos] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Cubículos favoritos del estudiante (HU028)
  const [favoriteIds, setFavoriteIds] = useState([]);
  const [onlyFavorites, setOnlyFavorites] = useState(false);
  const [togglingFavoriteId, setTogglingFavoriteId] = useState(null);

  // Control de expansión de chips "+N más" de recursos en tarjetas (HU029.10)
  const [expandedResourcesIds, setExpandedResourcesIds] = useState([]);

  // Modal de reporte de incidencia sobre cubículo (HU039.6, HU039.16)
  const [incidentCubiculo, setIncidentCubiculo] = useState(null);
  const [submittingIncident, setSubmittingIncident] = useState(false);
  const [incidentError, setIncidentError] = useState(null);
  const [incidentSuccess, setIncidentSuccess] = useState(null);

  const handleReportCubicleIncident = async (payload) => {
    setSubmittingIncident(true);
    setIncidentError(null);
    setIncidentSuccess(null);

    const res = await createIncident(payload);
    if (!res.success) {
      setIncidentError(res.error || 'No fue posible registrar la incidencia.');
    } else {
      setIncidentCubiculo(null);
      setIncidentSuccess('Incidencia reportada correctamente. Administración la revisará a la brevedad.');
    }
    setSubmittingIncident(false);
  };

  // Opciones auxiliares para filtros
  const [buildingsList, setBuildingsList] = useState([]);
  const [floorsList, setFloorsList] = useState([]);
  const [resourcesList, setResourcesList] = useState([]);

  // Estados de filtros
  const [selectedDate, setSelectedDate] = useState('');
  const [selectedStartTime, setSelectedStartTime] = useState('');
  const [selectedEndTime, setSelectedEndTime] = useState('');
  const [selectedBuilding, setSelectedBuilding] = useState('');
  const [selectedFloor, setSelectedFloor] = useState('');
  const [selectedMinCapacity, setSelectedMinCapacity] = useState('');
  const [selectedResourceIds, setSelectedResourceIds] = useState([]);
  const [filterError, setFilterError] = useState(null);
  const [operatingHoursPolicy, setOperatingHoursPolicy] = useState(DEFAULT_LIBRARY_OPERATING_HOURS);

  const todayISO = new Date().toISOString().split('T')[0];
  const dynamicTimeOptions = buildOperatingTimeOptions(selectedDate, operatingHoursPolicy);

  // Cargar edificios, pisos, catálogo de recursos y política de horarios (HU040)
  useEffect(() => {
    let mounted = true;
    async function loadAuxiliaryData() {
      const [bRes, fRes, rRes, hRes] = await Promise.all([
        getBuildings(),
        getFloors(),
        getResources(),
        getLibraryOperatingHoursPolicy(),
      ]);
      if (!mounted) return;
      if (bRes.success) setBuildingsList(bRes.data);
      if (fRes.success) setFloorsList(fRes.data);
      if (rRes.success) setResourcesList(rRes.data);
      if (hRes?.success && hRes.policy) setOperatingHoursPolicy(hRes.policy);
    }
    const handleHoursUpdated = (ev) => {
      if (ev?.detail) setOperatingHoursPolicy(ev.detail);
    };
    loadAuxiliaryData();
    if (typeof window !== 'undefined') {
      window.addEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
    }
    return () => {
      mounted = false;
      if (typeof window !== 'undefined') {
        window.removeEventListener(OPERATING_HOURS_UPDATED_EVENT, handleHoursUpdated);
      }
    };
  }, []);

  // Cargar cubículos favoritos del estudiante autenticado (HU028)
  useEffect(() => {
    let mounted = true;
    async function loadFavorites() {
      if (!user?.id) {
        setFavoriteIds([]);
        return;
      }
      const res = await getMyFavoriteCubicles(user.id);
      if (mounted && res.success) {
        setFavoriteIds(res.favoriteIds || []);
      }
    }
    loadFavorites();
    return () => {
      mounted = false;
    };
  }, [user?.id]);

  const handleToggleFavorite = async (cubiculoId) => {
    if (!user?.id || !cubiculoId) return;
    const isCurrentlyFav = favoriteIds.includes(cubiculoId);
    setTogglingFavoriteId(cubiculoId);

    const res = await toggleFavoriteCubicle(cubiculoId, user.id, isCurrentlyFav);
    if (res.success) {
      setFavoriteIds((prev) =>
        isCurrentlyFav ? prev.filter((id) => id !== cubiculoId) : Array.from(new Set([...prev, cubiculoId]))
      );
    }
    setTogglingFavoriteId(null);
  };

  // Cargar cubículos con los filtros activos
  const fetchCubiculosList = async () => {
    setLoading(true);
    setError(null);
    setFilterError(null);

    // Validar coherencia de rango horario si ambos están seleccionados
    if (selectedStartTime && selectedEndTime && selectedEndTime <= selectedStartTime) {
      setFilterError('La hora de fin debe ser posterior a la hora de inicio.');
      setLoading(false);
      return;
    }

    if (selectedDate) {
      const hoursCheck = validateLibraryOperatingHours(
        selectedDate,
        selectedStartTime || null,
        selectedEndTime || null,
        operatingHoursPolicy
      );
      if (!hoursCheck.valid) {
        setFilterError(hoursCheck.error);
        setCubiculos([]);
        setLoading(false);
        return;
      }
    }

    const filters = {
      buildingId: selectedBuilding || null,
      floorId: selectedFloor || null,
      minCapacity: selectedMinCapacity || null,
      date: selectedDate || null,
      startTime: selectedStartTime || null,
      endTime: selectedEndTime || null,
      resourceIds: selectedResourceIds
    };

    const result = await getCubiculos(filters);
    if (!result.success) {
      setError(result.error);
    } else {
      setCubiculos(result.data || []);
    }
    setLoading(false);
  };

  useEffect(() => {
    fetchCubiculosList();
  }, [
    selectedBuilding,
    selectedFloor,
    selectedMinCapacity,
    selectedDate,
    selectedStartTime,
    selectedEndTime,
    selectedResourceIds,
    operatingHoursPolicy
  ]);

  // Manejador de selección de recursos
  const toggleResource = (resourceId) => {
    setSelectedResourceIds((prev) =>
      prev.includes(resourceId)
        ? prev.filter((id) => id !== resourceId)
        : [...prev, resourceId]
    );
  };

  // Reset de filtros
  const handleResetFilters = () => {
    setSelectedDate('');
    setSelectedStartTime('');
    setSelectedEndTime('');
    setSelectedBuilding('');
    setSelectedFloor('');
    setSelectedMinCapacity('');
    setSelectedResourceIds([]);
    setOnlyFavorites(false);
    setFilterError(null);
  };

  // Badge de estado operativo general
  const renderEstadoBadge = (estado) => {
    const estadoNormalizado = (estado || '').toLowerCase().trim();

    if (isCubiculoAvailable(estadoNormalizado)) {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-emerald-50 text-emerald-700 border border-emerald-200">
          <span className="w-1.5 h-1.5 rounded-full bg-emerald-500"></span>
          <span>Disponible</span>
        </span>
      );
    }

    if (estadoNormalizado === 'occupied' || estadoNormalizado === 'ocupado') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-blue-50 text-blue-700 border border-blue-200">
          <Clock className="w-3 h-3 text-blue-600" />
          <span>Ocupado</span>
        </span>
      );
    }

    if (estadoNormalizado === 'maintenance' || estadoNormalizado === 'mantenimiento') {
      return (
        <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-amber-50 text-amber-700 border border-amber-200">
          <AlertTriangle className="w-3 h-3 text-amber-600" />
          <span>En mantenimiento</span>
        </span>
      );
    }

    return (
      <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-slate-100 text-slate-600 border border-slate-200">
        <XCircle className="w-3 h-3 text-slate-500" />
        <span>Deshabilitado</span>
      </span>
    );
  };

  const isTimeFilterActive = Boolean(selectedDate && selectedStartTime && selectedEndTime);
  const displayedCubiculos = onlyFavorites
    ? cubiculos.filter((c) => favoriteIds.includes(c.id))
    : cubiculos;

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Header Banner */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div className="flex items-center gap-4">
            <div className="w-12 h-12 rounded-xl bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
              <Grid3X3 className="w-6 h-6 text-[#1C22CF]" />
            </div>
            <div>
              <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight">
                Catálogo de Cubículos y Disponibilidad
              </h1>
              <p className="mt-1 text-xs sm:text-sm text-[#6B7280]">
                Consulta los espacios de estudio universitario, filtra por fecha, horario, piso y recursos en tiempo real.
              </p>
            </div>
          </div>

          {!loading && !error && (
            <div className="inline-flex items-center gap-2 px-3 py-1.5 bg-[#F7F8FC] border border-[#D9DEEA] rounded-lg text-xs font-semibold text-[#070B75] self-start sm:self-auto">
              <DoorClosed className="w-4 h-4 text-[#1C22CF]" />
              <span>{cubiculos.length} {cubiculos.length === 1 ? 'cubículo encontrado' : 'cubículos encontrados'}</span>
            </div>
          )}
        </div>
      </div>

      {/* Panel de Filtros Inteligentes */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#D9DEEA] p-5 shadow-sm space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[#EEF1F8] pb-3">
          <div className="flex items-center gap-2 text-xs font-bold text-[#070B75] uppercase tracking-wider">
            <Filter className="w-4 h-4 text-[#1C22CF]" />
            <span>Filtros de Disponibilidad en Tiempo Real</span>
          </div>

          <div className="flex items-center gap-3">
            <button
              type="button"
              data-testid="filter-only-favorites-btn"
              onClick={() => setOnlyFavorites((prev) => !prev)}
              className={`inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold border transition-colors ${
                onlyFavorites
                  ? 'bg-amber-50 text-amber-800 border-amber-300 shadow-2xs'
                  : 'bg-[#FFFFFF] text-[#070B75] border-[#D9DEEA] hover:bg-[#EEF1F8]'
              }`}
            >
              <Star
                className={`w-3.5 h-3.5 ${
                  onlyFavorites ? 'text-amber-500 fill-amber-400' : 'text-[#6B7280]'
                }`}
              />
              <span>Solo favoritos</span>
            </button>

            {(selectedDate || selectedStartTime || selectedEndTime || selectedBuilding || selectedFloor || selectedMinCapacity || selectedResourceIds.length > 0 || onlyFavorites) && (
              <button
                type="button"
                onClick={handleResetFilters}
                className="inline-flex items-center gap-1.5 text-xs text-[#DC2626] hover:opacity-80 font-semibold focus:outline-none"
              >
                <RotateCcw className="w-3.5 h-3.5" />
                <span>Limpiar filtros</span>
              </button>
            )}
          </div>
        </div>

        {filterError && (
          <div className="p-3 bg-[#DC2626]/10 border border-[#DC2626]/25 rounded-lg text-[#DC2626] text-xs flex items-center gap-2">
            <AlertCircle className="w-4 h-4 flex-shrink-0 text-[#DC2626]" />
            <span>{filterError}</span>
          </div>
        )}

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
          {/* Fecha */}
          <div>
            <label
              htmlFor="catalog-date-input"
              className="block text-[11px] font-semibold text-[#1F2937] uppercase tracking-wider mb-1"
            >
              Fecha
            </label>
            <div className="relative">
              <input
                id="catalog-date-input"
                name="selectedDate"
                type="date"
                min={todayISO}
                value={selectedDate}
                onChange={(e) => setSelectedDate(e.target.value)}
                className="w-full text-xs py-2 px-3 bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg text-[#1F2937] focus:outline-none focus:border-[#1C22CF] focus:ring-2 focus:ring-[#1C22CF]/20"
              />
            </div>
          </div>

          {/* Horario (Inicio y Fin) */}
          <div className="grid grid-cols-2 gap-2">
            <div>
              <label
                htmlFor="catalog-start-time"
                className="block text-[11px] font-semibold text-[#1F2937] uppercase tracking-wider mb-1"
              >
                Desde
              </label>
              <select
                id="catalog-start-time"
                name="selectedStartTime"
                value={selectedStartTime}
                onChange={(e) => setSelectedStartTime(e.target.value)}
                className="cbk-select w-full text-xs py-2 pl-2.5"
              >
                <option value="">Hora</option>
                {dynamicTimeOptions.slice(0, -1).map((time) => (
                  <option key={`start-${time}`} value={time}>
                    {time}
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label
                htmlFor="catalog-end-time"
                className="block text-[11px] font-semibold text-[#1F2937] uppercase tracking-wider mb-1"
              >
                Hasta
              </label>
              <select
                id="catalog-end-time"
                name="selectedEndTime"
                value={selectedEndTime}
                onChange={(e) => setSelectedEndTime(e.target.value)}
                className="cbk-select w-full text-xs py-2 pl-2.5"
              >
                <option value="">Hora</option>
                {dynamicTimeOptions.slice(1).map((time) => (
                  <option key={`end-${time}`} value={time}>
                    {time}
                  </option>
                ))}
              </select>
            </div>
          </div>

          {/* Edificio y Piso (Selects dependientes) */}
          <div className="grid grid-cols-2 gap-2">
            <div>
              <label
                htmlFor="catalog-building-select"
                className="block text-[11px] font-semibold text-[#1F2937] uppercase tracking-wider mb-1"
              >
                Edificio
              </label>
              <select
                id="catalog-building-select"
                name="selectedBuilding"
                data-testid="catalog-building-select"
                value={selectedBuilding}
                onChange={(e) => {
                  setSelectedBuilding(e.target.value);
                  setSelectedFloor('');
                }}
                className="cbk-select w-full text-xs py-2 pl-2.5"
              >
                <option value="">Todos</option>
                {buildingsList.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.nombre}
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label
                htmlFor="catalog-floor-select"
                className="block text-[11px] font-semibold text-[#1F2937] uppercase tracking-wider mb-1"
              >
                Piso
              </label>
              <select
                id="catalog-floor-select"
                name="selectedFloor"
                data-testid="catalog-floor-select"
                disabled={
                  Boolean(selectedBuilding) &&
                  floorsList.filter((f) => f.building_id === selectedBuilding).length === 0
                }
                value={selectedFloor}
                onChange={(e) => setSelectedFloor(e.target.value)}
                className="cbk-select w-full text-xs py-2 pl-2.5"
              >
                <option value="">Todos</option>
                {floorsList
                  .filter((f) => !selectedBuilding || f.building_id === selectedBuilding)
                  .map((f) => (
                    <option key={f.id} value={f.id}>
                      {f.nombre ? `${f.nombre} (Piso ${f.numero})` : `Piso ${f.numero}`}
                    </option>
                  ))}
              </select>
            </div>
          </div>

          {/* Capacidad Mínima */}
          <div>
            <label
              htmlFor="catalog-min-capacity-select"
              className="block text-[11px] font-semibold text-[#1F2937] uppercase tracking-wider mb-1"
            >
              Capacidad Mínima
            </label>
            <select
              id="catalog-min-capacity-select"
              name="selectedMinCapacity"
              value={selectedMinCapacity}
              onChange={(e) => setSelectedMinCapacity(e.target.value)}
              className="cbk-select w-full text-xs py-2 pl-3"
            >
              <option value="">Cualquier capacidad</option>
              <option value="1">Mínimo 1 estudiante</option>
              <option value="2">Mínimo 2 estudiantes</option>
              <option value="3">Mínimo 3 estudiantes</option>
              <option value="4">Mínimo 4 estudiantes</option>
              <option value="6">Mínimo 6 estudiantes</option>
              <option value="8">Mínimo 8 estudiantes</option>
              <option value="10">Mínimo 10 estudiantes</option>
            </select>
          </div>
        </div>

        {/* Filtro por Recursos (HU030) */}
        {resourcesList.length > 0 && (
          <div
            data-testid="catalog-resources-filter-section"
            className="pt-3 border-t border-[#EEF1F8]"
          >
            <div className="flex items-center justify-between gap-2 mb-2">
              <span className="block text-[11px] font-semibold text-[#6B7280] uppercase tracking-wider">
                Recursos
              </span>
              {selectedResourceIds.length > 0 && (
                <span
                  data-testid="selected-resources-count"
                  className="text-[11px] font-semibold text-[#1C22CF] bg-[#EEF1F8] px-2 py-0.5 rounded-full border border-[#D9DEEA]"
                >
                  {selectedResourceIds.length}{' '}
                  {selectedResourceIds.length === 1
                    ? 'recurso seleccionado'
                    : 'recursos seleccionados'}
                </span>
              )}
            </div>
            <div className="flex flex-wrap gap-2">
              {resourcesList.map((res) => {
                const isSelected = selectedResourceIds.includes(res.id);
                return (
                  <button
                    key={res.id}
                    type="button"
                    role="checkbox"
                    aria-checked={isSelected}
                    data-testid={`filter-resource-chip-${res.id}`}
                    onClick={() => toggleResource(res.id)}
                    className={`inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-medium border transition-colors focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/25 ${
                      isSelected
                        ? 'bg-[#1C22CF] text-[#FFFFFF] border-[#1C22CF] shadow-xs'
                        : 'bg-[#FFFFFF] text-[#1F2937] border-[#D9DEEA] hover:bg-[#EEF1F8]'
                    }`}
                  >
                    {isSelected ? (
                      <CheckSquare className="w-3.5 h-3.5 text-[#DDE2FF] flex-shrink-0" />
                    ) : (
                      <Square className="w-3.5 h-3.5 text-[#6B7280] flex-shrink-0" />
                    )}
                    {renderResourceIcon(res.icono)}
                    <span>{res.nombre}</span>
                  </button>
                );
              })}
            </div>
          </div>
        )}
      </div>

      {/* Estado de Carga */}
      {loading && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-12 text-center shadow-sm">
          <Loader2 className="w-8 h-8 mx-auto text-[#1C22CF] animate-spin mb-3" />
          <p className="text-sm font-semibold text-[#070B75]">Consultando disponibilidad en tiempo real...</p>
          <p className="text-xs text-[#6B7280] mt-1">Verificando estado de cubículos y horarios en Supabase</p>
        </div>
      )}

      {/* Estado de Error */}
      {!loading && error && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#DC2626]/30 p-8 text-center shadow-sm max-w-lg mx-auto">
          <div className="w-12 h-12 mx-auto rounded-full bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 flex items-center justify-center mb-3">
            <AlertCircle className="w-6 h-6" />
          </div>
          <h3 className="text-base font-bold text-[#070B75]">No fue posible consultar los cubículos</h3>
          <p className="text-xs text-[#6B7280] mt-1 mb-5">
            Ocurrió un error al consultar los registros en Supabase. Intenta nuevamente.
          </p>
          <button
            type="button"
            onClick={fetchCubiculosList}
            className="inline-flex items-center gap-2 px-4 py-2 bg-[#1C22CF] text-[#FFFFFF] text-xs font-semibold rounded-lg hover:bg-[#161BB0] transition-colors shadow-sm"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Reintentar</span>
          </button>
        </div>
      )}

      {/* Estado Vacío */}
      {!loading && !error && displayedCubiculos.length === 0 && (
        <div
          data-testid="empty-cubicles-message"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-12 text-center shadow-sm max-w-md mx-auto"
        >
          <div className="w-12 h-12 mx-auto rounded-full bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA] flex items-center justify-center mb-3">
            <DoorClosed className="w-6 h-6" />
          </div>
          <h3 className="text-base font-bold text-[#070B75]">
            {selectedResourceIds.length > 0
              ? EMPTY_RESOURCES_FILTER_MESSAGE
              : 'No se encontraron cubículos'}
          </h3>
          <p className="text-xs text-[#6B7280] mt-1 mb-4">
            No hay cubículos que coincidan con los filtros seleccionados. Intenta ampliar tus criterios.
          </p>
          <button
            type="button"
            onClick={handleResetFilters}
            className="inline-flex items-center gap-1.5 px-4 py-2 bg-[#1C22CF] text-[#FFFFFF] text-xs font-semibold rounded-lg hover:bg-[#161BB0] transition-colors"
          >
            <RotateCcw className="w-3.5 h-3.5" />
            <span>Restablecer filtros</span>
          </button>
        </div>
      )}

      {/* Cuadrícula de Tarjetas de Cubículos */}
      {!loading && !error && displayedCubiculos.length > 0 && (
        <div className="grid grid-cols-1 md:grid-cols-2 gap-5">
          {displayedCubiculos.map((c) => {
            const isBaseAvailable = isCubiculoAvailable(c.estado);
            const isSlotBlocked = Boolean(c.isTimeSlotOccupied);
            const canBook = isBaseAvailable && !isSlotBlocked;
            const isFavorite = favoriteIds.includes(c.id);

            // Construir enlace de reserva pre-rellenado
            const bookingParams = new URLSearchParams();
            if (selectedDate) bookingParams.set('fecha', selectedDate);
            if (selectedStartTime) bookingParams.set('horaInicio', selectedStartTime);
            if (selectedEndTime) bookingParams.set('horaFin', selectedEndTime);
            const bookingLink = `/reservar/${c.id}${bookingParams.toString() ? `?${bookingParams.toString()}` : ''}`;

            const buildingName = c.buildings?.nombre || 'Biblioteca Central';
            const floorName = c.floors?.nombre || (c.floor_id ? `Piso ${c.floors?.numero || ''}` : 'Planta Principal');
            const resources = extractActiveCubicleResources(c);
            const isResourcesExpanded = expandedResourcesIds.includes(c.id);
            const visibleResources =
              resources.length > 3 && !isResourcesExpanded
                ? resources.slice(0, 3)
                : resources;
            const hiddenResourcesCount = Math.max(0, resources.length - visibleResources.length);

            return (
              <div
                key={c.id}
                className="bg-[#FFFFFF] rounded-xl border border-[#D9DEEA] p-6 shadow-sm hover:border-[#1C22CF]/40 hover:shadow-md transition-all flex flex-col justify-between"
              >
                <div>
                  {/* Encabezado */}
                  <div className="flex items-start justify-between gap-3 border-b border-[#EEF1F8] pb-4 mb-4">
                    <div className="flex items-center gap-3">
                      <div className="w-11 h-11 rounded-lg bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA] flex items-center justify-center flex-shrink-0">
                        <DoorClosed className="w-6 h-6 text-[#1C22CF]" />
                      </div>
                      <div>
                        <div className="flex items-center gap-2">
                          <h2 className="text-base font-bold text-[#070B75]">
                            {c.nombre || `Cubículo`}
                          </h2>
                          {c.codigo && (
                            <span className="text-[10px] font-bold px-2 py-0.5 rounded bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]">
                              {c.codigo}
                            </span>
                          )}
                        </div>
                        <div className="flex items-center gap-1.5 text-xs text-[#6B7280] mt-1">
                          <MapPin className="w-3.5 h-3.5 text-[#6B7280] flex-shrink-0" />
                          <span>{buildingName} • {floorName} {c.area ? `(${c.area})` : ''}</span>
                        </div>
                      </div>
                    </div>

                    <div className="flex items-center gap-2">
                      <button
                        type="button"
                        data-testid={`favorite-toggle-btn-${c.id}`}
                        disabled={togglingFavoriteId === c.id}
                        onClick={() => handleToggleFavorite(c.id)}
                        aria-label={isFavorite ? 'Quitar de favoritos' : 'Agregar a favoritos'}
                        title={isFavorite ? 'Quitar de favoritos' : 'Agregar a favoritos'}
                        className={`p-1.5 rounded-lg border transition-colors ${
                          isFavorite
                            ? 'bg-amber-50 border-amber-200 text-amber-500 hover:bg-amber-100'
                            : 'bg-[#FFFFFF] border-[#D9DEEA] text-[#6B7280] hover:text-amber-500 hover:bg-[#EEF1F8]'
                        }`}
                      >
                        <Star className={`w-4 h-4 ${isFavorite ? 'fill-amber-400 text-amber-500' : ''}`} />
                      </button>

                      <CubicleStatusBadge
                        physicalStatus={c.estado}
                        isOccupied={Boolean(c.isOccupied)}
                        occupiedUntil={c.occupiedUntil}
                        variant="light"
                      />
                    </div>
                  </div>

                  {/* Alerta de Solapamiento Horario en Tiempo Real (HU010, HU033, HU034 & HU041) */}
                  {isTimeFilterActive && isBaseAvailable && (
                    <div className="mb-4">
                      {isSlotBlocked ? (
                        <div
                          data-testid={`cubicle-slot-blocked-alert-${c.id}`}
                          className="p-2.5 rounded-lg bg-rose-50 border border-rose-200 text-rose-800 text-xs flex items-center gap-2"
                        >
                          <Clock className="w-4 h-4 text-rose-600 flex-shrink-0" />
                          <span>
                            {c.unavailabilityReason === 'maintenance' ? (
                              <>
                                <strong>No disponible por mantenimiento</strong> ({selectedStartTime} - {selectedEndTime}).
                              </>
                            ) : c.unavailabilityReason === 'admin_block' ? (
                              <>
                                <strong>Bloqueado administrativamente</strong> ({selectedStartTime} - {selectedEndTime}).
                              </>
                            ) : (
                              <>
                                <strong>Ocupado en tu horario</strong> ({selectedStartTime} - {selectedEndTime}). Elige otro rango.
                              </>
                            )}
                          </span>
                        </div>
                      ) : (
                        <div
                          data-testid={`cubicle-slot-available-alert-${c.id}`}
                          className="p-2.5 rounded-lg bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs flex items-center gap-2"
                        >
                          <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
                          <span>
                            {isIntervalCoveringCurrentMoment(selectedDate, selectedStartTime, selectedEndTime) ? (
                              <>
                                <strong>Disponible ahora</strong> para el turno seleccionado ({selectedStartTime} - {selectedEndTime}).
                              </>
                            ) : (
                              <>
                                <strong>100% Disponible</strong> para el turno seleccionado ({selectedStartTime} - {selectedEndTime}).
                              </>
                            )}
                          </span>
                        </div>
                      )}
                    </div>
                  )}

                  {/* Detalles: Capacidad y Descripción */}
                  <div className="space-y-3 mb-4">
                    <div className="flex items-center gap-2">
                      <span className="inline-flex items-center gap-1.5 px-2.5 py-1 bg-[#F7F8FC] rounded-md border border-[#D9DEEA] text-xs font-semibold text-[#1F2937]">
                        <Users className="w-3.5 h-3.5 text-[#1C22CF]" />
                        <span>Capacidad: {c.capacidad ? `${c.capacidad} estudiantes` : 'No especificada'}</span>
                      </span>

                      {c.area && (
                        <span className="inline-flex items-center gap-1 px-2.5 py-1 bg-[#EEF1F8] rounded-md border border-[#D9DEEA] text-xs font-medium text-[#070B75]">
                          <Layers className="w-3.5 h-3.5 text-[#1C22CF]" />
                          <span>{c.area}</span>
                        </span>
                      )}
                    </div>

                    {c.descripcion && (
                      <p className="text-xs text-[#6B7280] leading-relaxed bg-[#F7F8FC] p-3 rounded-lg border border-[#E2E6F0]">
                        {c.descripcion}
                      </p>
                    )}

                    {/* Lista de Recursos Asociados (HU029.10) */}
                    {resources.length > 0 && (
                      <div className="pt-1">
                        <span className="text-[10px] font-bold text-[#6B7280] uppercase tracking-wider block mb-1.5">
                          Equipamiento Incluido:
                        </span>
                        <div className="flex flex-wrap items-center gap-1.5">
                          {visibleResources.map((res) => (
                            <span
                              key={res.id}
                              data-testid={`cubicle-resource-badge-${c.id}-${res.id}`}
                              className="inline-flex items-center gap-1 px-2 py-0.5 rounded bg-[#EEF1F8] border border-[#D9DEEA] text-[11px] font-medium text-[#1F2937]"
                            >
                              {renderResourceIcon(res.icono)}
                              <span>{res.nombre}</span>
                            </span>
                          ))}
                          {hiddenResourcesCount > 0 && (
                            <button
                              type="button"
                              data-testid={`cubicle-resources-more-${c.id}`}
                              onClick={() =>
                                setExpandedResourcesIds((prev) =>
                                  prev.includes(c.id) ? prev : [...prev, c.id]
                                )
                              }
                              className="inline-flex items-center px-2 py-0.5 rounded bg-[#EEF1F8] hover:bg-[#D9DEEA]/60 border border-[#D9DEEA] text-[11px] font-semibold text-[#1C22CF] transition-colors"
                            >
                              +{hiddenResourcesCount} más
                            </button>
                          )}
                        </div>
                      </div>
                    )}
                  </div>
                </div>

                {/* Acción de Reserva y Reporte de Incidencia (HU039.16) */}
                <div className="pt-3 border-t border-[#EEF1F8] mt-2 space-y-2">
                  {canBook ? (
                    <Link
                      to={bookingLink}
                      className="w-full inline-flex items-center justify-center gap-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold px-4 py-2.5 rounded-lg transition-colors shadow-sm"
                    >
                      <CalendarPlus className="w-3.5 h-3.5 text-[#DDE2FF]" />
                      <span>{isTimeFilterActive ? 'Reservar este turno' : 'Solicitar Reserva'}</span>
                    </Link>
                  ) : (
                    <button
                      type="button"
                      disabled
                      className="w-full inline-flex items-center justify-center gap-2 bg-[#EEF1F8] text-[#6B7280] text-xs font-medium px-4 py-2.5 rounded-lg border border-[#D9DEEA] cursor-not-allowed"
                    >
                      <span>
                        {c.unavailabilityReason === 'maintenance'
                          ? 'No disponible por mantenimiento'
                          : c.unavailabilityReason === 'admin_block'
                          ? 'Bloqueado administrativamente'
                          : isSlotBlocked
                          ? 'Horario no disponible'
                          : 'No disponible para reserva'}
                      </span>
                    </button>
                  )}

                  <button
                    type="button"
                    data-testid={`report-cubicle-incident-btn-${c.id}`}
                    onClick={() => {
                      setIncidentError(null);
                      setIncidentCubiculo(c);
                    }}
                    className="w-full inline-flex items-center justify-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold text-amber-700 bg-amber-50/70 hover:bg-amber-100/80 border border-amber-200 transition-colors"
                  >
                    <AlertTriangle className="w-3.5 h-3.5" />
                    <span>Reportar incidencia</span>
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {incidentSuccess && (
        <div
          data-testid="cubicle-incident-success"
          className="p-4 rounded-xl bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs font-semibold flex items-center gap-2"
        >
          <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
          <span>{incidentSuccess}</span>
        </div>
      )}

      <IncidentReportModal
        isOpen={Boolean(incidentCubiculo)}
        cubiculo={incidentCubiculo}
        reserva={null}
        isSubmitting={submittingIncident}
        externalError={incidentError}
        onClose={() => {
          setIncidentCubiculo(null);
          setIncidentError(null);
        }}
        onSubmit={handleReportCubicleIncident}
      />
    </div>
  );
}
