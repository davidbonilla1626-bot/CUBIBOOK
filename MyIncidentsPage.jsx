import React, { useState, useEffect } from 'react';
import {
  AlertTriangle,
  DoorClosed,
  Calendar,
  Clock,
  CheckCircle2,
  AlertCircle,
  Loader2,
  RefreshCw,
  PlusCircle,
} from 'lucide-react';
import { getMyIncidents, createIncident } from '../services/incidentsService';
import { getCubiculos } from '../services/cubiculosService';
import IncidentReportModal from '../components/IncidentReportModal';
import { INCIDENT_STATUS_UI_OPTIONS } from '../constants/formCatalogs';

/**
 * Vista Estudiante: Mis Incidencias (HU039.16)
 * Muestra las incidencias reportadas por el estudiante autenticado con estado, tipo,
 * cubículo, fecha y detalle/resolución, permitiendo también reportar una nueva incidencia.
 */
export default function MyIncidentsPage() {
  const [incidents, setIncidents] = useState([]);
  const [cubiculos, setCubiculos] = useState([]);
  const [selectedCubiculoId, setSelectedCubiculoId] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Modal de nueva incidencia
  const [modalOpen, setModalOpen] = useState(false);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [submitError, setSubmitError] = useState(null);
  const [successMessage, setSuccessMessage] = useState(null);

  const loadData = async () => {
    setLoading(true);
    setError(null);
    const [incRes, cubRes] = await Promise.all([
      getMyIncidents(),
      getCubiculos(),
    ]);

    if (!incRes.success) {
      setError(incRes.error || 'No fue posible cargar tus incidencias.');
    } else {
      setIncidents(incRes.data || []);
    }

    if (cubRes?.success && Array.isArray(cubRes.data)) {
      setCubiculos(cubRes.data);
      if (!selectedCubiculoId && cubRes.data.length > 0) {
        setSelectedCubiculoId(cubRes.data[0].id);
      }
    }
    setLoading(false);
  };

  useEffect(() => {
    loadData();
  }, []);

  const handleCreateIncident = async (payload) => {
    setIsSubmitting(true);
    setSubmitError(null);
    setSuccessMessage(null);

    const res = await createIncident(payload);
    if (!res.success) {
      setSubmitError(res.error || 'No fue posible registrar la incidencia.');
    } else {
      setModalOpen(false);
      setSuccessMessage('Tu incidencia fue registrada correctamente. Administración la revisará a la brevedad.');
      await loadData();
    }
    setIsSubmitting(false);
  };

  const renderStatusBadge = (status, statusLabel) => {
    switch (status) {
      case 'open':
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-amber-50 text-amber-700 border border-amber-200">
            <Clock className="w-3 h-3" />
            <span>{statusLabel || 'Abierta'}</span>
          </span>
        );
      case 'in_progress':
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA]">
            <Clock className="w-3 h-3" />
            <span>{statusLabel || 'En progreso'}</span>
          </span>
        );
      case 'resolved':
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-emerald-50 text-emerald-700 border border-emerald-200">
            <CheckCircle2 className="w-3 h-3" />
            <span>{statusLabel || 'Resuelta'}</span>
          </span>
        );
      case 'closed':
      default:
        return (
          <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]">
            <span>{statusLabel || 'Cerrada'}</span>
          </span>
        );
    }
  };

  const selectedCubiculoObj = cubiculos.find((c) => c.id === selectedCubiculoId) || null;

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Encabezado */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div className="flex items-center gap-4">
            <div className="w-12 h-12 rounded-xl bg-amber-50 text-amber-700 border border-amber-200 flex items-center justify-center flex-shrink-0">
              <AlertTriangle className="w-6 h-6" />
            </div>
            <div>
              <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight">
                Mis Incidencias Reportadas
              </h1>
              <p className="mt-1 text-xs sm:text-sm text-[#6B7280]">
                Consulta el seguimiento y resolución de los reportes que has enviado a administración.
              </p>
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            {incidents.length > 0 && (
              <select
                id="my-incidents-status-filter"
                name="statusFilter"
                aria-label="Filtrar mis incidencias por estado"
                data-testid="my-incidents-status-filter"
                value={statusFilter}
                onChange={(e) => setStatusFilter(e.target.value)}
                className="cbk-select pl-3 py-2 text-xs font-medium"
              >
                <option value="all">Todos los estados</option>
                {INCIDENT_STATUS_UI_OPTIONS.map((opt) => (
                  <option key={opt.value} value={opt.value}>
                    {opt.label}
                  </option>
                ))}
              </select>
            )}

            {cubiculos.length > 0 && (
              <select
                id="my-incidents-cubicle-select"
                name="selectedCubiculoId"
                aria-label="Seleccionar cubículo para reportar incidencia"
                data-testid="my-incidents-cubicle-select"
                value={selectedCubiculoId}
                onChange={(e) => setSelectedCubiculoId(e.target.value)}
                className="cbk-select pl-3 py-2 text-xs font-medium"
              >
                {cubiculos.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.nombre} {c.codigo ? `(${c.codigo})` : ''}
                  </option>
                ))}
              </select>
            )}

            <button
              type="button"
              data-testid="open-new-incident-btn"
              disabled={!selectedCubiculoObj}
              onClick={() => {
                setSubmitError(null);
                setModalOpen(true);
              }}
              className="inline-flex items-center gap-2 px-4 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold transition-colors shadow-sm disabled:opacity-50"
            >
              <PlusCircle className="w-4 h-4 text-[#DDE2FF]" />
              <span>Reportar incidencia</span>
            </button>
          </div>
        </div>
      </div>

      {successMessage && (
        <div
          data-testid="incident-created-success"
          className="p-4 rounded-xl bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs font-semibold flex items-center gap-2"
        >
          <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
          <span>{successMessage}</span>
        </div>
      )}

      {loading && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-12 text-center shadow-sm">
          <Loader2 className="w-8 h-8 mx-auto text-[#1C22CF] animate-spin mb-3" />
          <p className="text-sm font-semibold text-[#070B75]">Cargando tus incidencias...</p>
        </div>
      )}

      {!loading && error && (
        <div className="bg-[#FFFFFF] rounded-xl border border-[#DC2626]/30 p-8 text-center shadow-sm max-w-lg mx-auto">
          <AlertCircle className="w-8 h-8 mx-auto text-[#DC2626] mb-2" />
          <p className="text-xs text-[#1F2937] font-semibold mb-4">{error}</p>
          <button
            type="button"
            onClick={loadData}
            className="inline-flex items-center gap-2 px-4 py-2 bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold rounded-lg transition-colors"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Reintentar</span>
          </button>
        </div>
      )}

      {!loading && !error && incidents.length === 0 && (
        <div
          data-testid="my-incidents-empty"
          className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-10 text-center shadow-sm max-w-md mx-auto"
        >
          <AlertTriangle className="w-8 h-8 mx-auto text-[#6B7280] mb-3" />
          <h3 className="text-base font-bold text-[#070B75]">No has reportado incidencias</h3>
          <p className="text-xs text-[#6B7280] mt-1">
            Puedes reportar un problema desde cualquier cubículo o desde tus reservas activas.
          </p>
        </div>
      )}

      {!loading && !error && incidents.length > 0 && (
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          {incidents
            .filter((inc) => statusFilter === 'all' || inc.status === statusFilter)
            .map((inc) => (
            <div
              key={inc.id}
              data-testid={`my-incident-card-${inc.id}`}
              className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 shadow-sm flex flex-col justify-between gap-4"
            >
              <div className="space-y-3">
                <div className="flex items-start justify-between gap-2 border-b border-[#EEF1F8] pb-3">
                  <div>
                    <span className="inline-block px-2 py-0.5 rounded bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] text-[11px] font-semibold mb-1">
                      {inc.tipo_label}
                    </span>
                    <h3 className="text-sm font-bold text-[#070B75]">{inc.titulo}</h3>
                  </div>
                  {renderStatusBadge(inc.status, inc.status_label)}
                </div>

                <div className="flex flex-wrap items-center gap-3 text-xs text-[#6B7280]">
                  <span className="inline-flex items-center gap-1.5 font-semibold text-[#1C22CF]">
                    <DoorClosed className="w-3.5 h-3.5" />
                    <span>
                      {inc.cubiculo_nombre}
                      {inc.cubiculo_codigo ? ` (${inc.cubiculo_codigo})` : ''}
                    </span>
                  </span>
                  {inc.reserva_fecha && (
                    <span className="inline-flex items-center gap-1 text-[#6B7280]">
                      <Calendar className="w-3.5 h-3.5" />
                      <span>
                        Reserva: {inc.reserva_fecha}{' '}
                        {inc.reserva_hora_inicio ? `(${inc.reserva_hora_inicio} - ${inc.reserva_hora_fin})` : ''}
                      </span>
                    </span>
                  )}
                </div>

                <p className="text-xs text-[#6B7280] bg-[#F7F8FC] p-3 rounded-lg border border-[#E2E6F0]">
                  {inc.descripcion}
                </p>

                {inc.resolution_note && (
                  <div
                    data-testid={`incident-resolution-box-${inc.id}`}
                    className="p-3 rounded-lg bg-emerald-50/70 border border-emerald-200 text-xs text-emerald-900 space-y-1"
                  >
                    <strong className="block text-emerald-800">Resolución de administración:</strong>
                    <p>{inc.resolution_note}</p>
                    {inc.resolved_at_sv && (
                      <span className="block text-[11px] text-emerald-700">
                        Resuelta el: {inc.resolved_at_sv}
                      </span>
                    )}
                  </div>
                )}
              </div>

              <div className="pt-2 border-t border-[#EEF1F8] flex items-center justify-between text-[11px] text-[#6B7280]">
                <span>Reportada: {inc.created_at_sv || inc.created_at}</span>
                <span>Prioridad: {inc.prioridad_label}</span>
              </div>
            </div>
          ))}
        </div>
      )}

      <IncidentReportModal
        isOpen={modalOpen}
        cubiculo={selectedCubiculoObj}
        reserva={null}
        isSubmitting={isSubmitting}
        externalError={submitError}
        onClose={() => {
          setModalOpen(false);
          setSubmitError(null);
        }}
        onSubmit={handleCreateIncident}
      />
    </div>
  );
}
