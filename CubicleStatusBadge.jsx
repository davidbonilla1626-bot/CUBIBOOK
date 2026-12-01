import React from 'react';
import { Clock, AlertTriangle, XCircle } from 'lucide-react';
import { resolveCubicleVisualState } from '../services/cubiculosService';

/**
 * Badge reutilizable para el Estado Visual de Cubículos (HU015)
 * Soporta variante 'light' (Portal Estudiante) y 'dark' (Panel Administrador)
 * Prioridad visual:
 * 1. maintenance -> "En mantenimiento" (amarillo/ámbar)
 * 2. disabled    -> "Deshabilitado" (gris)
 * 3. occupied    -> "Ocupado" (rojo/coral)
 * 4. available   -> "Disponible" (verde)
 */
export default function CubicleStatusBadge({
  physicalStatus,
  isOccupied = false,
  occupiedUntil = null,
  variant = 'light',
  showDetail = true,
}) {
  const state = resolveCubicleVisualState({
    physicalStatus,
    isOccupied,
    occupiedUntil,
  });

  const isDark = variant === 'dark';

  if (state.visualStatus === 'maintenance') {
    return (
      <span
        data-testid="cubicle-status-badge"
        data-status="maintenance"
        className={`inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold border ${
          isDark
            ? 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25'
            : 'bg-amber-50 text-amber-700 border-amber-200'
        }`}
      >
        <AlertTriangle className={`w-3 h-3 ${isDark ? 'text-[#D97706]' : 'text-amber-600'}`} />
        <span>En mantenimiento</span>
      </span>
    );
  }

  if (state.visualStatus === 'disabled') {
    return (
      <span
        data-testid="cubicle-status-badge"
        data-status="disabled"
        className={`inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold border ${
          isDark
            ? 'bg-[#EEF1F8] text-[#6B7280] border-[#D9DEEA]'
            : 'bg-[#EEF1F8] text-[#6B7280] border-[#D9DEEA]'
        }`}
      >
        <XCircle className={`w-3 h-3 ${isDark ? 'text-[#6B7280]' : 'text-[#6B7280]'}`} />
        <span>Deshabilitado</span>
      </span>
    );
  }

  if (state.visualStatus === 'occupied') {
    return (
      <div className="inline-flex flex-col items-end gap-0.5">
        <span
          data-testid="cubicle-status-badge"
          data-status="occupied"
          className={`inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold border ${
            isDark
              ? 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25'
              : 'bg-rose-50 text-rose-700 border-rose-200'
          }`}
        >
          <Clock className={`w-3 h-3 ${isDark ? 'text-[#DC2626]' : 'text-rose-600'}`} />
          <span>Ocupado</span>
        </span>
        {showDetail && state.occupiedUntil && (
          <span
            className={`text-[10px] font-medium ${
              isDark ? 'text-[#DC2626]' : 'text-rose-600'
            }`}
          >
            Ocupado hasta {state.occupiedUntil}
          </span>
        )}
      </div>
    );
  }

  return (
    <span
      data-testid="cubicle-status-badge"
      data-status="available"
      className={`inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-xs font-semibold border ${
        isDark
          ? 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25'
          : 'bg-emerald-50 text-emerald-700 border-emerald-200'
      }`}
    >
      <span className={`w-1.5 h-1.5 rounded-full ${isDark ? 'bg-[#16A34A]' : 'bg-emerald-500'}`}></span>
      <span>Disponible</span>
    </span>
  );
}
