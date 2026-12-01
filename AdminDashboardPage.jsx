import React, { useState, useEffect, useCallback } from 'react';
import { Link } from 'react-router-dom';
import {
  getAdminDashboardStats,
  getRecentReservationsAdmin,
  updateReservationStatusAdmin,
  getActivityLogsAdmin,
  getAllCubiculosAdmin,
  getBuildingsAdmin,
  getFloorsAdmin,
  getElSalvadorTodayISO,
  ADMIN_STATS_ERROR_MESSAGE,
} from '../../services/adminService';
import {
  getAdminOccupancyStatistics,
  resolveOccupancyPeriodDates,
  OCCUPANCY_PERIOD_PRESETS,
  OCCUPANCY_EMPTY_MESSAGE,
} from '../../services/occupancyStatsService';
import {
  exportAdminOccupancyPDF,
  exportAdminOccupancyCSV,
} from '../../services/adminReportsService';
import {
  DoorClosed,
  CalendarCheck2,
  Users,
  Clock,
  CheckCircle2,
  AlertTriangle,
  XCircle,
  PlusCircle,
  ArrowRight,
  Loader2,
  RefreshCw,
  Sparkles,
  ScrollText,
  Check,
  Wrench,
  BarChart3,
  FileText,
  Download,
  Award,
  TrendingDown,
  Filter,
} from 'lucide-react';

export default function AdminDashboardPage() {
  const [stats, setStats] = useState(null);
  const [recentReservas, setRecentReservas] = useState([]);
  const [recentLogs, setRecentLogs] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [actionLoadingId, setActionLoadingId] = useState(null);

  // HU032 & HU031: Estado de Estadísticas Avanzadas de Ocupación y Reportes
  const defaultPeriod = resolveOccupancyPeriodDates({
    preset: OCCUPANCY_PERIOD_PRESETS.LAST_7_DAYS,
  });
  const [periodPreset, setPeriodPreset] = useState(OCCUPANCY_PERIOD_PRESETS.LAST_7_DAYS);
  const [customStartDate, setCustomStartDate] = useState(defaultPeriod.startDate);
  const [customEndDate, setCustomEndDate] = useState(defaultPeriod.endDate);
  const [selectedBuildingId, setSelectedBuildingId] = useState('');
  const [selectedFloorId, setSelectedFloorId] = useState('');
  const [selectedCubiculoId, setSelectedCubiculoId] = useState('');
  const [catalogBuildings, setCatalogBuildings] = useState([]);
  const [catalogFloors, setCatalogFloors] = useState([]);
  const [catalogCubicles, setCatalogCubicles] = useState([]);
  const [occupancyStats, setOccupancyStats] = useState(null);
  const [occupancyLoading, setOccupancyLoading] = useState(false);
  const [occupancyError, setOccupancyError] = useState(null);
  const [exportingFormat, setExportingFormat] = useState(null);
  const [exportFeedback, setExportFeedback] = useState(null);

  const loadOccupancyStats = useCallback(
    async (overrideParams = {}) => {
      const activePreset = overrideParams.preset ?? periodPreset;
      const resolvedDates = resolveOccupancyPeriodDates({
        preset: activePreset,
        startDate: overrideParams.startDate ?? customStartDate,
        endDate: overrideParams.endDate ?? customEndDate,
      });

      if (!resolvedDates.valid) {
        setOccupancyError(resolvedDates.error);
        return;
      }

      setOccupancyLoading(true);
      setOccupancyError(null);

      try {
        const res = await getAdminOccupancyStatistics({
          preset: activePreset,
          startDate: resolvedDates.startDate,
          endDate: resolvedDates.endDate,
          buildingId: (overrideParams.buildingId ?? selectedBuildingId) || null,
          floorId: (overrideParams.floorId ?? selectedFloorId) || null,
          cubiculoId: (overrideParams.cubiculoId ?? selectedCubiculoId) || null,
        });

        if (!res.success || !res.data) {
          setOccupancyError(res.error || 'No fue posible cargar las estadísticas de ocupación.');
        } else {
          setOccupancyStats(res.data);
        }
      } catch (err) {
        setOccupancyError(err.message || 'No fue posible cargar las estadísticas de ocupación.');
      } finally {
        setOccupancyLoading(false);
      }
    },
    [
      periodPreset,
      customStartDate,
      customEndDate,
      selectedBuildingId,
      selectedFloorId,
      selectedCubiculoId,
    ]
  );

  const loadData = async () => {
    setLoading(true);
    setError(null);
    try {
      const [statsRes, reservasRes, logsRes, buildingsRes, floorsRes, cubiclesRes] =
        await Promise.all([
          getAdminDashboardStats(),
          getRecentReservationsAdmin(8),
          getActivityLogsAdmin(6),
          typeof getBuildingsAdmin === 'function'
            ? getBuildingsAdmin().catch(() => ({ success: false, data: [] }))
            : Promise.resolve({ success: false, data: [] }),
          typeof getFloorsAdmin === 'function'
            ? getFloorsAdmin().catch(() => ({ success: false, data: [] }))
            : Promise.resolve({ success: false, data: [] }),
          typeof getAllCubiculosAdmin === 'function'
            ? getAllCubiculosAdmin().catch(() => ({ success: false, data: [] }))
            : Promise.resolve({ success: false, data: [] }),
        ]);

      if (!statsRes.success || !statsRes.data) {
        setError(statsRes.error || ADMIN_STATS_ERROR_MESSAGE);
      } else {
        setStats(statsRes.data);
      }

      // Métricas/listas secundarias: si fallan, no rompen la página principal
      if (reservasRes?.success) {
        setRecentReservas(reservasRes.data || []);
      }
      if (logsRes?.success) {
        setRecentLogs(logsRes.data || []);
      }
      if (buildingsRes?.success) {
        setCatalogBuildings(buildingsRes.data || []);
      }
      if (floorsRes?.success) {
        setCatalogFloors(floorsRes.data || []);
      }
      if (cubiclesRes?.success) {
        setCatalogCubicles(cubiclesRes.data || []);
      }
    } catch (err) {
      console.error('❌ [AdminDashboardPage] Error cargando dashboard:', err);
      setError(ADMIN_STATS_ERROR_MESSAGE);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    loadData();
  }, []);

  useEffect(() => {
    loadOccupancyStats();
  }, [loadOccupancyStats]);

  const handlePresetChange = (newPreset) => {
    setPeriodPreset(newPreset);
    if (newPreset !== OCCUPANCY_PERIOD_PRESETS.CUSTOM) {
      const resolved = resolveOccupancyPeriodDates({ preset: newPreset });
      setCustomStartDate(resolved.startDate);
      setCustomEndDate(resolved.endDate);
    }
  };

  const handleExportReport = async (format) => {
    if (exportingFormat) return;
    const resolvedDates = resolveOccupancyPeriodDates({
      preset: periodPreset,
      startDate: customStartDate,
      endDate: customEndDate,
    });
    if (!resolvedDates.valid) {
      setOccupancyError(resolvedDates.error);
      return;
    }

    setExportingFormat(format);
    setExportFeedback(null);

    const bObj = catalogBuildings.find((b) => b.id === selectedBuildingId);
    const fObj = catalogFloors.find((f) => f.id === selectedFloorId);
    const cObj = catalogCubicles.find((c) => c.id === selectedCubiculoId);

    const exportParams = {
      preset: periodPreset,
      startDate: resolvedDates.startDate,
      endDate: resolvedDates.endDate,
      buildingId: selectedBuildingId || null,
      floorId: selectedFloorId || null,
      cubiculoId: selectedCubiculoId || null,
      filterLabels: {
        buildingName: bObj ? bObj.nombre : null,
        floorName: fObj ? fObj.nombre || `Nivel ${fObj.numero}` : null,
        cubicleName: cObj ? `${cObj.nombre} (${cObj.codigo})` : null,
      },
    };

    try {
      const res =
        format === 'CSV'
          ? await exportAdminOccupancyCSV(exportParams)
          : await exportAdminOccupancyPDF(exportParams);

      if (!res.success) {
        setExportFeedback({
          type: 'error',
          message: res.error || 'No fue posible exportar el reporte.',
        });
      } else {
        setExportFeedback({
          type: 'success',
          message: `Reporte ${format} generado (${res.fileName}).`,
        });
      }
    } catch (err) {
      setExportFeedback({
        type: 'error',
        message: err.message || 'Error al exportar el reporte.',
      });
    } finally {
      setExportingFormat(null);
    }
  };

  const handleUpdateStatus = async (reservaId, newStatus) => {
    setActionLoadingId(reservaId);
    const res = await updateReservationStatusAdmin(reservaId, newStatus);
    if (res.success) {
      await loadData();
    } else {
      alert(res.error || 'No fue posible actualizar el estado de la reserva.');
    }
    setActionLoadingId(null);
  };

  const renderStatusBadge = (estado) => {
    switch (estado) {
      case 'confirmed':
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25">
            <CheckCircle2 className="w-3 h-3" />
            <span>Confirmada</span>
          </span>
        );
      case 'pending':
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/25">
            <Clock className="w-3 h-3" />
            <span>Pendiente</span>
          </span>
        );
      case 'cancelled':
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25">
            <XCircle className="w-3 h-3" />
            <span>Cancelada</span>
          </span>
        );
      case 'completed':
      default:
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]">
            <Check className="w-3 h-3" />
            <span>Completada</span>
          </span>
        );
    }
  };

  if (loading) {
    return (
      <div className="flex flex-col items-center justify-center p-16 text-[#6B7280]">
        <Loader2 className="w-8 h-8 animate-spin text-[#1C22CF] mb-3" />
        <p className="text-sm">Cargando métricas y estadísticas del sistema...</p>
      </div>
    );
  }

  if (error || !stats) {
    return (
      <div className="bg-[#FFFFFF] border border-[#DC2626]/30 p-8 rounded-xl text-center max-w-md mx-auto shadow-sm">
        <AlertTriangle className="w-8 h-8 text-[#DC2626] mx-auto mb-3" />
        <h3 className="text-[#070B75] font-bold text-base">Error al cargar estadísticas</h3>
        <p className="text-[#6B7280] text-xs mt-1 mb-4">{error || ADMIN_STATS_ERROR_MESSAGE}</p>
        <button
          onClick={loadData}
          className="px-4 py-2 bg-[#1C22CF] hover:bg-[#161BB0] text-white rounded-lg text-xs font-semibold inline-flex items-center gap-2"
        >
          <RefreshCw className="w-3.5 h-3.5" />
          <span>Reintentar</span>
        </button>
      </div>
    );
  }

  const { cubiculos, reservas, usuarios } = stats;
  const totalReservasCount = reservas.total || 0;
  const pct = (val) => (totalReservasCount > 0 ? Math.round((val / totalReservasCount) * 100) : 0);

  return (
    <div className="space-y-8 animate-fadeIn">
      {/* Top Banner */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] border-t-4 border-t-[#1C22CF] p-6 sm:p-8 flex flex-col md:flex-row md:items-center justify-between gap-6 shadow-sm">
        <div>
          <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-[#1C22CF]/10 border border-[#1C22CF]/20 text-[#1C22CF] text-xs font-semibold mb-3">
            <span className="w-2 h-2 rounded-full bg-[#1C22CF] animate-pulse"></span>
            <span>Panel en Tiempo Real</span>
          </div>
          <h1 className="text-2xl sm:text-3xl font-extrabold text-[#070B75] tracking-tight">
            Centro de Control Administrativo
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1 max-w-2xl leading-relaxed">
            Supervisa el estado de los espacios de estudio, aprueba solicitudes de reserva, gestiona recursos y audita los movimientos de la plataforma.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-3">
          <Link
            to="/admin/cubicles"
            className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white text-xs font-semibold transition-colors shadow-sm"
          >
            <PlusCircle className="w-4 h-4" />
            <span>Gestionar Cubículos</span>
          </Link>
          <button
            onClick={loadData}
            className="inline-flex items-center gap-2 px-3 py-2.5 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors"
          >
            <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Actualizar</span>
          </button>
        </div>
      </div>

      {/* FILA 1: TARJETAS PRINCIPALES (Total cubículos, Disponibles, En mantenimiento, Reservas de hoy, Usuarios registrados) */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-4">
        {/* Card 1: Total de cubículos */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] border-t-2 border-t-[#1C22CF] p-5 shadow-sm hover:border-[#D9DEEA] transition-colors">
          <div className="flex items-center justify-between">
            <span className="text-[11px] font-bold text-[#6B7280] uppercase tracking-wider">
              Total de cubículos
            </span>
            <div className="w-8 h-8 rounded-lg bg-[#1C22CF]/10 text-[#1C22CF] border border-[#1C22CF]/20 flex items-center justify-center">
              <DoorClosed className="w-4 h-4" />
            </div>
          </div>
          <div className="mt-3">
            <div className="flex items-baseline gap-2">
              <span data-testid="kpi-total-cubicles" className="text-3xl font-extrabold text-[#070B75]">
                {cubiculos.total}
              </span>
              <span className="text-xs text-[#6B7280]">registrados</span>
            </div>
            <div className="mt-2 pt-2 border-t border-[#E2E6F0] flex items-center justify-between text-[11px]">
              <span className="text-[#6B7280]">Deshabilitados: {cubiculos.deshabilitados}</span>
              <span className="text-[#1C22CF] font-semibold">Cap: {cubiculos.capacidadTotal}</span>
            </div>
          </div>
        </div>

        {/* Card 2: Cubículos disponibles */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] border-t-2 border-t-[#16A34A] p-5 shadow-sm hover:border-[#D9DEEA] transition-colors">
          <div className="flex items-center justify-between">
            <span className="text-[11px] font-bold text-[#6B7280] uppercase tracking-wider">
              Cubículos disponibles
            </span>
            <div className="w-8 h-8 rounded-lg bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/20 flex items-center justify-center">
              <CheckCircle2 className="w-4 h-4" />
            </div>
          </div>
          <div className="mt-3">
            <div className="flex items-baseline gap-2">
              <span data-testid="kpi-available-cubicles" className="text-3xl font-extrabold text-[#070B75]">
                {cubiculos.disponibles}
              </span>
              <span className="text-xs text-[#16A34A] font-semibold">habilitados</span>
            </div>
            <div className="mt-2 pt-2 border-t border-[#E2E6F0] flex items-center justify-between text-[11px]">
              <span className="text-[#6B7280]">Estado: available</span>
              <Link to="/admin/cubicles" className="text-[#1C22CF] hover:underline font-semibold">
                Ver catálogo
              </Link>
            </div>
          </div>
        </div>

        {/* Card 3: En mantenimiento */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] border-t-2 border-t-[#D97706] p-5 shadow-sm hover:border-[#D9DEEA] transition-colors">
          <div className="flex items-center justify-between">
            <span className="text-[11px] font-bold text-[#6B7280] uppercase tracking-wider">
              En mantenimiento
            </span>
            <div className="w-8 h-8 rounded-lg bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/20 flex items-center justify-center">
              <Wrench className="w-4 h-4" />
            </div>
          </div>
          <div className="mt-3">
            <div className="flex items-baseline gap-2">
              <span data-testid="kpi-maintenance-cubicles" className="text-3xl font-extrabold text-[#070B75]">
                {cubiculos.mantenimiento}
              </span>
              <span className="text-xs text-[#D97706] font-semibold">en revisión</span>
            </div>
            <div className="mt-2 pt-2 border-t border-[#E2E6F0] flex items-center justify-between text-[11px]">
              <span className="text-[#6B7280]">Estado: maintenance</span>
              <span className="text-[#6B7280]">{cubiculos.deshabilitados} inactivos</span>
            </div>
          </div>
        </div>

        {/* Card 4: Reservas de hoy (Fecha local America/El_Salvador) */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] border-t-2 border-t-[#2563EB] p-5 shadow-sm hover:border-[#D9DEEA] transition-colors">
          <div className="flex items-center justify-between">
            <span className="text-[11px] font-bold text-[#6B7280] uppercase tracking-wider">
              Reservas de hoy
            </span>
            <div className="w-8 h-8 rounded-lg bg-[#2563EB]/10 text-[#2563EB] border border-[#2563EB]/20 flex items-center justify-center">
              <Clock className="w-4 h-4" />
            </div>
          </div>
          <div className="mt-3">
            <div className="flex items-baseline gap-2">
              <span data-testid="kpi-reservations-today" className="text-3xl font-extrabold text-[#070B75]">
                {reservas.hoy}
              </span>
              <span className="text-xs text-[#6B7280]">turnos hoy</span>
            </div>
            <div className="mt-2 pt-2 border-t border-[#E2E6F0] flex items-center justify-between text-[11px]">
              <span className="text-[#6B7280]">{stats.fechaReferencia}</span>
              <span className="text-[#1C22CF] font-semibold">{reservas.total} total</span>
            </div>
          </div>
        </div>

        {/* Card 5: Usuarios registrados (Estudiantes únicos) */}
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] border-t-2 border-t-[#1C22CF] p-5 shadow-sm hover:border-[#D9DEEA] transition-colors">
          <div className="flex items-center justify-between">
            <span className="text-[11px] font-bold text-[#6B7280] uppercase tracking-wider">
              Usuarios registrados
            </span>
            <div className="w-8 h-8 rounded-lg bg-[#1C22CF]/10 text-[#1C22CF] border border-[#1C22CF]/20 flex items-center justify-center">
              <Users className="w-4 h-4" />
            </div>
          </div>
          <div className="mt-3">
            <div className="flex items-baseline gap-2">
              <span data-testid="kpi-total-students" className="text-3xl font-extrabold text-[#070B75]">
                {usuarios.estudiantes ?? usuarios.total}
              </span>
              <span className="text-xs text-[#6B7280]">estudiantes</span>
            </div>
            <div className="mt-2 pt-2 border-t border-[#E2E6F0] flex items-center justify-between text-[11px]">
              <span className="text-[#6B7280]">Rol: student</span>
              <Link to="/admin/users" className="text-[#1C22CF] hover:underline font-semibold">
                Ver padrón
              </Link>
            </div>
          </div>
        </div>
      </div>

      {/* FILA 2: RESUMEN DE RESERVAS POR ESTADO + GRÁFICO DE DISTRIBUCIÓN REAL */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm space-y-5">
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2 border-b border-[#E2E6F0] pb-4">
          <div>
            <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
              <CalendarCheck2 className="w-4 h-4 text-[#1C22CF]" />
              <span>Resumen de Reservas por Estado</span>
            </h2>
            <p className="text-xs text-[#6B7280] mt-0.5">
              Distribución real de solicitudes según los estados oficiales del sistema
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-3 text-xs font-semibold text-[#6B7280]">
            <span>
              Total acumulado: <strong className="text-[#070B75]">{reservas.total}</strong> reservas
            </span>
            <span
              data-testid="kpi-no-shows-today"
              className="px-2.5 py-1 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/20 text-[#DC2626]"
            >
              No-shows hoy: <strong>{reservas.noShowsHoy ?? 0}</strong> (Total: {reservas.noShows ?? 0})
            </span>
          </div>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
          {/* Pendientes (pending) */}
          <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#D97706]/25 flex items-center justify-between">
            <div>
              <span className="text-xs font-semibold text-[#D97706] block">Pendientes</span>
              <span data-testid="kpi-pending-reservations" className="text-2xl font-extrabold text-[#070B75] mt-1 block">
                {reservas.pendientes}
              </span>
              <span className="text-[11px] text-[#6B7280]">{pct(reservas.pendientes)}% del total</span>
            </div>
            <div className="w-10 h-10 rounded-lg bg-[#D97706]/10 text-[#D97706] border border-[#D97706]/25 flex items-center justify-center">
              <Clock className="w-5 h-5" />
            </div>
          </div>

          {/* Confirmadas (confirmed) */}
          <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#16A34A]/25 flex items-center justify-between">
            <div>
              <span className="text-xs font-semibold text-[#16A34A] block">Confirmadas</span>
              <span data-testid="kpi-confirmed-reservations" className="text-2xl font-extrabold text-[#070B75] mt-1 block">
                {reservas.confirmadas}
              </span>
              <span className="text-[11px] text-[#6B7280]">{pct(reservas.confirmadas)}% del total</span>
            </div>
            <div className="w-10 h-10 rounded-lg bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25 flex items-center justify-center">
              <CheckCircle2 className="w-5 h-5" />
            </div>
          </div>

          {/* Canceladas (cancelled) */}
          <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#DC2626]/25 flex items-center justify-between">
            <div>
              <span className="text-xs font-semibold text-[#DC2626] block">Canceladas</span>
              <span data-testid="kpi-cancelled-reservations" className="text-2xl font-extrabold text-[#070B75] mt-1 block">
                {reservas.canceladas}
              </span>
              <span className="text-[11px] text-[#6B7280]">{pct(reservas.canceladas)}% del total</span>
            </div>
            <div className="w-10 h-10 rounded-lg bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 flex items-center justify-center">
              <XCircle className="w-5 h-5" />
            </div>
          </div>

          {/* Completadas (completed) */}
          <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#D9DEEA] flex items-center justify-between">
            <div>
              <span className="text-xs font-semibold text-[#6B7280] block">Completadas</span>
              <span data-testid="kpi-completed-reservations" className="text-2xl font-extrabold text-[#070B75] mt-1 block">
                {reservas.completadas ?? 0}
              </span>
              <span className="text-[11px] text-[#6B7280]">{pct(reservas.completadas ?? 0)}% del total</span>
            </div>
            <div className="w-10 h-10 rounded-lg bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] flex items-center justify-center">
              <Check className="w-5 h-5" />
            </div>
          </div>
        </div>

        {/* Gráfico 1: Barra de proporción de reservas por estado (datos 100% reales) */}
        {totalReservasCount > 0 && (
          <div className="space-y-2 pt-1">
            <div className="h-2.5 w-full rounded-full bg-[#EEF1F8] overflow-hidden flex">
              {reservas.pendientes > 0 && (
                <div
                  style={{ width: `${(reservas.pendientes / totalReservasCount) * 100}%` }}
                  className="bg-[#D97706] h-full"
                  title={`Pendientes: ${reservas.pendientes}`}
                />
              )}
              {reservas.confirmadas > 0 && (
                <div
                  style={{ width: `${(reservas.confirmadas / totalReservasCount) * 100}%` }}
                  className="bg-[#16A34A] h-full"
                  title={`Confirmadas: ${reservas.confirmadas}`}
                />
              )}
              {reservas.canceladas > 0 && (
                <div
                  style={{ width: `${(reservas.canceladas / totalReservasCount) * 100}%` }}
                  className="bg-[#DC2626] h-full"
                  title={`Canceladas: ${reservas.canceladas}`}
                />
              )}
              {(reservas.completadas ?? 0) > 0 && (
                <div
                  style={{ width: `${((reservas.completadas ?? 0) / totalReservasCount) * 100}%` }}
                  className="bg-[#1C22CF] h-full"
                  title={`Completadas: ${reservas.completadas}`}
                />
              )}
            </div>
          </div>
        )}
      </div>

      {/* FILA 2.5 (HU032 & HU031): ESTADÍSTICAS AVANZADAS DE OCUPACIÓN Y REPORTES PDF/CSV */}
      <div
        data-testid="occupancy-statistics-section"
        className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm space-y-6"
      >
        <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-4 border-b border-[#E2E6F0] pb-4">
          <div>
            <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
              <BarChart3 className="w-4 h-4 text-[#1C22CF]" />
              <span>Estadísticas de ocupación</span>
            </h2>
            <p className="text-xs text-[#6B7280] mt-0.5">
              Métricas avanzadas de uso por período, participación de horas reservadas y exportación oficial (America/El_Salvador)
            </p>
          </div>

          {/* Botones de exportación HU031 */}
          <div className="flex flex-wrap items-center gap-2.5">
            <button
              type="button"
              data-testid="btn-export-occupancy-pdf"
              disabled={Boolean(exportingFormat) || occupancyLoading}
              onClick={() => handleExportReport('PDF')}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] disabled:opacity-50 text-white text-xs font-semibold transition-colors shadow-sm"
            >
              {exportingFormat === 'PDF' ? (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              ) : (
                <FileText className="w-3.5 h-3.5" />
              )}
              <span>Exportar PDF</span>
            </button>
            <button
              type="button"
              data-testid="btn-export-occupancy-csv"
              disabled={Boolean(exportingFormat) || occupancyLoading}
              onClick={() => handleExportReport('CSV')}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-[#16A34A] hover:opacity-90 disabled:opacity-50 text-white text-xs font-semibold transition-colors shadow-sm"
            >
              {exportingFormat === 'CSV' ? (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              ) : (
                <Download className="w-3.5 h-3.5" />
              )}
              <span>Exportar CSV</span>
            </button>
          </div>
        </div>

        {/* Filtros temporales (HU032.3) y filtros opcionales por ubicación/cubículo (HU032.4) */}
        <div className="bg-[#EEF1F8] rounded-xl border border-[#D9DEEA] p-4 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <div className="flex flex-wrap items-center gap-2">
              <span className="text-xs font-semibold text-[#070B75] inline-flex items-center gap-1 mr-1">
                <Filter className="w-3.5 h-3.5 text-[#1C22CF]" />
                <span>Período:</span>
              </span>
              {[
                { id: OCCUPANCY_PERIOD_PRESETS.TODAY, label: 'Hoy' },
                { id: OCCUPANCY_PERIOD_PRESETS.LAST_7_DAYS, label: 'Últimos 7 días' },
                { id: OCCUPANCY_PERIOD_PRESETS.LAST_30_DAYS, label: 'Últimos 30 días' },
                { id: OCCUPANCY_PERIOD_PRESETS.CUSTOM, label: 'Rango personalizado' },
              ].map((p) => (
                <button
                  key={p.id}
                  type="button"
                  data-testid={`period-preset-${p.id}`}
                  onClick={() => handlePresetChange(p.id)}
                  className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-colors ${
                    periodPreset === p.id
                      ? 'bg-[#1C22CF] text-white shadow-sm'
                      : 'bg-[#FFFFFF] text-[#070B75] hover:bg-[#F7F8FC] border border-[#D9DEEA]'
                  }`}
                >
                  {p.label}
                </button>
              ))}
            </div>

            {occupancyStats?.period && (
              <span
                data-testid="occupancy-active-period-badge"
                className="text-xs text-[#6B7280] font-medium"
              >
                Período activo:{' '}
                <strong className="text-[#070B75]">
                  {occupancyStats.period.start_date} al {occupancyStats.period.end_date}
                </strong>
              </span>
            )}
          </div>

          {periodPreset === OCCUPANCY_PERIOD_PRESETS.CUSTOM && (
            <div className="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-3 gap-3 pt-2 border-t border-[#D9DEEA]">
              <div>
                <label
                  htmlFor="occupancy-start-date"
                  className="block text-[11px] font-semibold text-[#070B75] mb-1"
                >
                  Fecha inicial
                </label>
                <input
                  id="occupancy-start-date"
                  data-testid="occupancy-start-date"
                  type="date"
                  value={customStartDate}
                  onChange={(e) => setCustomStartDate(e.target.value)}
                  className="w-full px-3 py-1.5 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] text-xs focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>
              <div>
                <label
                  htmlFor="occupancy-end-date"
                  className="block text-[11px] font-semibold text-[#070B75] mb-1"
                >
                  Fecha final
                </label>
                <input
                  id="occupancy-end-date"
                  data-testid="occupancy-end-date"
                  type="date"
                  value={customEndDate}
                  onChange={(e) => setCustomEndDate(e.target.value)}
                  className="w-full px-3 py-1.5 rounded-lg bg-[#FFFFFF] border border-[#D9DEEA] text-[#1F2937] text-xs focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>
            </div>
          )}

          {/* Filtros opcionales: Edificio, Piso, Cubículo */}
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-3 pt-2 border-t border-[#D9DEEA]">
            <div>
              <label
                htmlFor="occupancy-filter-building"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Edificio
              </label>
              <select
                id="occupancy-filter-building"
                name="selectedBuildingId"
                data-testid="occupancy-filter-building"
                value={selectedBuildingId}
                onChange={(e) => {
                  setSelectedBuildingId(e.target.value);
                  setSelectedFloorId('');
                  setSelectedCubiculoId('');
                }}
                className="cbk-select w-full pl-3 py-1.5 text-xs"
              >
                <option value="">Todos los edificios</option>
                {catalogBuildings.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.nombre}
                  </option>
                ))}
              </select>
            </div>

            <div>
              <label
                htmlFor="occupancy-filter-floor"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Piso / Nivel
              </label>
              <select
                id="occupancy-filter-floor"
                name="selectedFloorId"
                data-testid="occupancy-filter-floor"
                value={selectedFloorId}
                onChange={(e) => {
                  setSelectedFloorId(e.target.value);
                  setSelectedCubiculoId('');
                }}
                className="cbk-select w-full pl-3 py-1.5 text-xs"
              >
                <option value="">Todos los pisos</option>
                {catalogFloors
                  .filter((f) => !selectedBuildingId || f.building_id === selectedBuildingId)
                  .map((f) => (
                    <option key={f.id} value={f.id}>
                      {f.nombre || `Nivel ${f.numero}`}
                    </option>
                  ))}
              </select>
            </div>

            <div>
              <label
                htmlFor="occupancy-filter-cubicle"
                className="block text-[11px] font-semibold text-[#070B75] mb-1"
              >
                Cubículo
              </label>
              <select
                id="occupancy-filter-cubicle"
                name="selectedCubiculoId"
                data-testid="occupancy-filter-cubicle"
                value={selectedCubiculoId}
                onChange={(e) => setSelectedCubiculoId(e.target.value)}
                className="cbk-select w-full pl-3 py-1.5 text-xs"
              >
                <option value="">Todos los cubículos</option>
                {catalogCubicles
                  .filter(
                    (c) =>
                      (!selectedBuildingId || c.building_id === selectedBuildingId) &&
                      (!selectedFloorId || c.floor_id === selectedFloorId)
                  )
                  .map((c) => (
                    <option key={c.id} value={c.id}>
                      {c.nombre} ({c.codigo})
                    </option>
                  ))}
              </select>
            </div>
          </div>
        </div>

        {exportFeedback && (
          <div
            data-testid="export-report-feedback"
            className={`px-4 py-2.5 rounded-lg text-xs font-semibold border ${
              exportFeedback.type === 'error'
                ? 'bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626]'
                : 'bg-[#16A34A]/10 border-[#16A34A]/25 text-[#16A34A]'
            }`}
          >
            {exportFeedback.message}
          </div>
        )}

        {occupancyError && (
          <div
            data-testid="occupancy-stats-error"
            className="px-4 py-3 rounded-lg bg-[#DC2626]/10 border border-[#DC2626]/25 text-[#DC2626] text-xs font-semibold"
          >
            {occupancyError}
          </div>
        )}

        {occupancyLoading ? (
          <div className="py-8 flex items-center justify-center gap-2 text-[#6B7280] text-xs">
            <Loader2 className="w-4 h-4 animate-spin text-[#1C22CF]" />
            <span>Calculando estadísticas de ocupación del período...</span>
          </div>
        ) : occupancyStats ? (
          <>
            {/* Tarjetas resumen del período (HU032.1 & HU032.12) */}
            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-3">
              <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0]">
                <span className="text-[11px] font-semibold text-[#6B7280] block">
                  Total en período
                </span>
                <span
                  data-testid="occ-kpi-total"
                  className="text-2xl font-extrabold text-[#070B75] mt-1 block"
                >
                  {occupancyStats.summary.total_reservations}
                </span>
                <span className="text-[11px] text-[#6B7280]">
                  Conf: {occupancyStats.summary.confirmed} | Comp: {occupancyStats.summary.completed}
                </span>
              </div>

              <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#1C22CF]/20">
                <span className="text-[11px] font-semibold text-[#1C22CF] block">
                  Horas reservadas
                </span>
                <span
                  data-testid="occ-kpi-reserved-hours"
                  className="text-2xl font-extrabold text-[#070B75] mt-1 block"
                >
                  {occupancyStats.summary.reserved_hours} h
                </span>
                <span className="text-[11px] text-[#6B7280]">
                  Reservas válidas del período
                </span>
              </div>

              <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#DC2626]/20">
                <span className="text-[11px] font-semibold text-[#DC2626] block">
                  Tasa de cancelación
                </span>
                <span
                  data-testid="occ-kpi-cancel-rate"
                  className="text-2xl font-extrabold text-[#070B75] mt-1 block"
                >
                  {occupancyStats.summary.cancel_rate}%
                </span>
                <span className="text-[11px] text-[#6B7280]">
                  {occupancyStats.summary.cancelled} canceladas
                </span>
              </div>

              <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#D97706]/20">
                <span className="text-[11px] font-semibold text-[#D97706] block">
                  Tasa de No-Show
                </span>
                <span
                  data-testid="occ-kpi-noshow-rate"
                  className="text-2xl font-extrabold text-[#070B75] mt-1 block"
                >
                  {occupancyStats.summary.no_show_rate}%
                </span>
                <span className="text-[11px] text-[#6B7280]">
                  {occupancyStats.summary.no_show} inasistencias
                </span>
              </div>

              <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#16A34A]/20 space-y-1.5">
                <div className="flex items-center gap-1.5 text-[11px] font-semibold text-[#16A34A]">
                  <Award className="w-3.5 h-3.5" />
                  <span>Más usado:</span>
                  <strong data-testid="occ-kpi-most-used" className="text-[#070B75] truncate">
                    {occupancyStats.summary.most_used_cubicle
                      ? `${occupancyStats.summary.most_used_cubicle.nombre} (${occupancyStats.summary.most_used_cubicle.codigo})`
                      : 'N/A'}
                  </strong>
                </div>
                <div className="flex items-center gap-1.5 text-[11px] font-semibold text-[#6B7280]">
                  <TrendingDown className="w-3.5 h-3.5 text-[#D97706]" />
                  <span>Menos usado:</span>
                  <strong data-testid="occ-kpi-least-used" className="text-[#1F2937] truncate">
                    {occupancyStats.summary.least_used_cubicle
                      ? `${occupancyStats.summary.least_used_cubicle.nombre} (${occupancyStats.summary.least_used_cubicle.codigo})`
                      : 'N/A'}
                  </strong>
                </div>
              </div>
            </div>

            {/* Estado vacío cuando no hay datos en el período (HU032.14) */}
            {occupancyStats.isEmpty ? (
              <div
                data-testid="occupancy-empty-state"
                className="p-8 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] text-center text-[#6B7280]"
              >
                <BarChart3 className="w-8 h-8 text-[#1C22CF]/50 mx-auto mb-2" />
                <p className="text-sm font-semibold text-[#070B75]">{OCCUPANCY_EMPTY_MESSAGE}</p>
                <p className="text-xs text-[#6B7280] mt-1">
                  Ajusta el rango de fechas o los filtros de ubicación para analizar otros registros.
                </p>
              </div>
            ) : (
              /* Visualización de distribuciones (HU032.13): Por cubículo, por día y por franja horaria */
              <div className="grid grid-cols-1 lg:grid-cols-3 gap-5">
                {/* 1. Uso y participación por cubículo */}
                <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] space-y-3">
                  <div className="flex items-center justify-between">
                    <h3 className="text-xs font-bold text-[#070B75] uppercase tracking-wider">
                      Participación de uso por cubículo
                    </h3>
                    <span className="text-[11px] text-[#6B7280]">
                      % horas reservadas
                    </span>
                  </div>
                  <div className="space-y-2.5 max-h-60 overflow-y-auto pr-1">
                    {occupancyStats.cubicles.map((cub) => (
                      <div key={cub.cubiculo_id || cub.codigo} className="space-y-1">
                        <div className="flex items-center justify-between text-xs">
                          <span className="font-semibold text-[#1F2937] truncate">
                            {cub.nombre} ({cub.codigo})
                          </span>
                          <span className="text-[#1C22CF] font-semibold">
                            {cub.total_reservas} res. · {cub.horas_reservadas} h ({cub.participacion_uso}%)
                          </span>
                        </div>
                        <div className="h-2 w-full rounded-full bg-[#EEF1F8] overflow-hidden">
                          <div
                            style={{ width: `${Math.min(100, Math.max(4, cub.participacion_uso))}%` }}
                            className="h-full bg-[#1C22CF] rounded-full"
                          />
                        </div>
                      </div>
                    ))}
                  </div>
                </div>

                {/* 2. Reservas por día */}
                <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] space-y-3">
                  <div className="flex items-center justify-between">
                    <h3 className="text-xs font-bold text-[#070B75] uppercase tracking-wider">
                      Reservas por día
                    </h3>
                    <span className="text-[11px] text-[#6B7280]">
                      {occupancyStats.by_day.length} día(s)
                    </span>
                  </div>
                  <div className="space-y-2.5 max-h-60 overflow-y-auto pr-1">
                    {(() => {
                      const maxDayRes = Math.max(
                        1,
                        ...occupancyStats.by_day.map((d) => d.total_reservas)
                      );
                      return occupancyStats.by_day.map((day) => (
                        <div key={day.fecha} className="space-y-1">
                          <div className="flex items-center justify-between text-xs">
                            <span className="font-semibold text-[#1F2937]">{day.fecha}</span>
                            <span className="text-[#16A34A] font-semibold">
                              {day.total_reservas} res. ({day.horas_reservadas} h)
                            </span>
                          </div>
                          <div className="h-2 w-full rounded-full bg-[#EEF1F8] overflow-hidden">
                            <div
                              style={{
                                width: `${Math.min(100, Math.round((day.total_reservas / maxDayRes) * 100))}%`,
                              }}
                              className="h-full bg-[#16A34A] rounded-full"
                            />
                          </div>
                        </div>
                      ));
                    })()}
                  </div>
                </div>

                {/* 3. Distribución por franja horaria */}
                <div className="p-4 rounded-xl bg-[#F7F8FC] border border-[#E2E6F0] space-y-3">
                  <div className="flex items-center justify-between">
                    <h3 className="text-xs font-bold text-[#070B75] uppercase tracking-wider">
                      Distribución por franja horaria
                    </h3>
                    <span className="text-[11px] text-[#6B7280]">Hora inicio</span>
                  </div>
                  <div className="space-y-2.5 max-h-60 overflow-y-auto pr-1">
                    {(() => {
                      const maxHourRes = Math.max(
                        1,
                        ...occupancyStats.by_hour.map((h) => h.total_reservas)
                      );
                      return occupancyStats.by_hour.map((slot) => (
                        <div key={slot.hora} className="space-y-1">
                          <div className="flex items-center justify-between text-xs">
                            <span className="font-semibold text-[#1F2937]">{slot.hora}</span>
                            <span className="text-[#2563EB] font-semibold">
                              {slot.total_reservas} res. ({slot.horas_reservadas} h)
                            </span>
                          </div>
                          <div className="h-2 w-full rounded-full bg-[#EEF1F8] overflow-hidden">
                            <div
                              style={{
                                width: `${Math.min(100, Math.round((slot.total_reservas / maxHourRes) * 100))}%`,
                              }}
                              className="h-full bg-[#2563EB] rounded-full"
                            />
                          </div>
                        </div>
                      ));
                    })()}
                  </div>
                </div>
              </div>
            )}
          </>
        ) : null}
      </div>

      {/* FILA 3: RESERVAS RECIENTES & ACTIVIDAD RECIENTE */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        {/* Reservas recientes (2 Cols) */}
        <div className="lg:col-span-2 bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm">
          <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-4 mb-4">
            <div>
              <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <CalendarCheck2 className="w-4 h-4 text-[#1C22CF]" />
                <span>Reservas recientes</span>
              </h2>
              <p className="text-xs text-[#6B7280] mt-0.5">
                Últimas solicitudes registradas en el sistema (ordenadas de la más reciente a la más antigua)
              </p>
            </div>
            <Link
              to="/admin/reservations"
              className="text-xs font-semibold text-[#1C22CF] hover:text-[#161BB0] flex items-center gap-1"
            >
              <span>Ver todas</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </Link>
          </div>

          {recentReservas.length === 0 ? (
            <div className="p-8 text-center text-[#6B7280]">
              <CalendarCheck2 className="w-8 h-8 text-[#1C22CF]/40 mx-auto mb-2" />
              <p className="text-sm font-semibold text-[#070B75]">Sin reservas registradas</p>
              <p className="text-xs mt-1">Aún no existen reservas recientes para mostrar.</p>
            </div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs text-[#1F2937]">
                <thead className="bg-[#F3F5FA] border-b border-[#E2E6F0] text-[11px] font-bold text-[#070B75] uppercase tracking-wider">
                  <tr>
                    <th className="py-2.5 px-3">Estudiante</th>
                    <th className="py-2.5 px-3">Cubículo</th>
                    <th className="py-2.5 px-3">Fecha</th>
                    <th className="py-2.5 px-3">Hora</th>
                    <th className="py-2.5 px-3">Estado</th>
                    <th className="py-2.5 px-3 text-right">Acción rápida</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E6F0]">
                  {recentReservas.map((r) => {
                    const isOperating = actionLoadingId === r.id;
                    const studentName =
                      r.profiles?.nombre ||
                      (r.profiles?.nombres
                        ? `${r.profiles.nombres} ${r.profiles.apellidos || ''}`.trim()
                        : null) ||
                      r.profiles?.codigo ||
                      'Estudiante';
                    const cubicleLabel = r.cubiculos?.codigo
                      ? `${r.cubiculos.nombre || 'Cubículo'} (${r.cubiculos.codigo})`
                      : r.cubiculos?.nombre || 'Cubículo';

                    return (
                      <tr key={r.id} className="hover:bg-[#F7F8FC] transition-colors">
                        <td className="py-3 px-3 font-semibold text-[#1F2937]">{studentName}</td>
                        <td className="py-3 px-3 text-[#6B7280]">{cubicleLabel}</td>
                        <td className="py-3 px-3 text-[#6B7280]">{r.fecha}</td>
                        <td className="py-3 px-3 text-[#1C22CF] font-medium">
                          {r.hora_inicio?.slice(0, 5)} - {r.hora_fin?.slice(0, 5)}
                        </td>
                        <td className="py-3 px-3">{renderStatusBadge(r.estado)}</td>
                        <td className="py-3 px-3 text-right">
                          {r.estado === 'pending' ? (
                            <div className="inline-flex items-center justify-end gap-1.5">
                              <button
                                type="button"
                                disabled={isOperating}
                                onClick={() => handleUpdateStatus(r.id, 'confirmed')}
                                className="px-2.5 py-1 rounded bg-[#16A34A] hover:opacity-90 text-white text-[11px] font-semibold inline-flex items-center gap-1 transition-colors disabled:opacity-50"
                              >
                                <CheckCircle2 className="w-3 h-3" />
                                <span>Confirmar</span>
                              </button>
                              <button
                                type="button"
                                disabled={isOperating}
                                onClick={() => handleUpdateStatus(r.id, 'cancelled')}
                                className="px-2.5 py-1 rounded bg-[#DC2626]/10 hover:bg-[#DC2626]/20 text-[#DC2626] border border-[#DC2626]/25 text-[11px] font-semibold inline-flex items-center gap-1 transition-colors disabled:opacity-50"
                              >
                                <XCircle className="w-3 h-3" />
                                <span>Cancelar</span>
                              </button>
                            </div>
                          ) : (
                            <span className="text-[11px] text-[#6B7280]">—</span>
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

        {/* Actividad Reciente (1 Col) */}
        <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 shadow-sm flex flex-col justify-between">
          <div>
            <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-4 mb-4">
              <h2 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <ScrollText className="w-4 h-4 text-[#1C22CF]" />
                <span>Actividad Reciente</span>
              </h2>
              <Link
                to="/admin/logs"
                className="text-xs font-semibold text-[#1C22CF] hover:text-[#161BB0]"
              >
                Auditoría
              </Link>
            </div>

            {recentLogs.length === 0 ? (
              <p className="text-xs text-[#6B7280] py-6 text-center">Sin eventos registrados aún.</p>
            ) : (
              <div className="space-y-3">
                {recentLogs.map((log) => (
                  <div key={log.id} className="text-xs p-2.5 rounded-lg bg-[#F7F8FC] border border-[#E2E6F0]">
                    <div className="flex items-center justify-between font-semibold text-[#070B75]">
                      <span>{log.action}</span>
                      <span className="text-[10px] text-[#6B7280]">
                        {new Date(log.created_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                      </span>
                    </div>
                    <p className="text-[11px] text-[#6B7280] mt-0.5 truncate">
                      {log.entity} #{log.entity_id?.slice(0, 8)}
                    </p>
                  </div>
                ))}
              </div>
            )}
          </div>

          <div className="pt-4 border-t border-[#E2E6F0] mt-4">
            <Link
              to="/admin/resources"
              className="w-full inline-flex items-center justify-center gap-2 px-3 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] text-xs font-semibold border border-[#D9DEEA] transition-colors"
            >
              <Sparkles className="w-3.5 h-3.5 text-[#1C22CF]" />
              <span>Configuración de Recursos</span>
            </Link>
          </div>
        </div>
      </div>
    </div>
  );
}
