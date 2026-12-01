import React, { useState, useEffect } from 'react';
import { AlertTriangle, AlertCircle, Loader2, X } from 'lucide-react';
import {
  validateCancellationPayload,
} from '../services/cancellationService';
import {
  STUDENT_CANCELLATION_UI_OPTIONS,
  ADMIN_CANCELLATION_UI_OPTIONS,
  SELECT_PLACEHOLDER_LABEL,
} from '../constants/formCatalogs';

/**
 * Modal reutilizable de Cancelación con Motivo Controlado (HU037.11 & HU037.12)
 * Soporta vista de Estudiante (isAdmin = false) y vista de Administrador (isAdmin = true).
 */
export default function ReservationCancelModal({
  reserva,
  isOpen = false,
  isAdmin = false,
  isSubmitting = false,
  externalError = null,
  onClose,
  onConfirm,
}) {
  const [reason, setReason] = useState('');
  const [note, setNote] = useState('');
  const [localError, setLocalError] = useState(null);

  useEffect(() => {
    if (isOpen) {
      setReason('');
      setNote('');
      setLocalError(null);
    }
  }, [isOpen, reserva?.id]);

  if (!isOpen || !reserva) return null;

  const reasonsCatalog = isAdmin ? ADMIN_CANCELLATION_UI_OPTIONS : STUDENT_CANCELLATION_UI_OPTIONS;
  const cubicleName =
    reserva.cubicleName ||
    reserva.cubiculos?.nombre ||
    (reserva.cubiculos?.codigo ? `Cubículo ${reserva.cubiculos.codigo}` : 'el cubículo');
  const fecha = reserva.fecha || '';
  const startTime = (reserva.hora_inicio || reserva.startTime || '').slice(0, 5);
  const endTime = (reserva.hora_fin || reserva.endTime || '').slice(0, 5);
  const studentName =
    reserva.studentName ||
    reserva.profiles?.nombre ||
    (reserva.profiles?.nombres
      ? `${reserva.profiles.nombres} ${reserva.profiles.apellidos || ''}`.trim()
      : null);

  const handleSubmit = (e) => {
    e.preventDefault();
    setLocalError(null);

    const check = validateCancellationPayload({
      reason,
      note,
      isAdmin,
    });

    if (!check.valid) {
      setLocalError(check.error);
      return;
    }

    if (onConfirm) {
      onConfirm({
        reservaId: reserva.id || reserva.reserva_id,
        reason: check.cleanReason,
        note: check.cleanNote,
      });
    }
  };

  const displayError = localError || externalError;

  return (
    <div
      data-testid="reservation-cancel-modal"
      className={`fixed inset-0 z-50 flex items-center justify-center p-4 backdrop-blur-xs animate-fadeIn ${
        isAdmin ? 'bg-[#070B75]/35' : 'bg-[#070B75]/30'
      }`}
    >
      <div
        className={`rounded-2xl border shadow-2xl max-w-md w-full max-h-[90vh] overflow-y-auto p-5 sm:p-6 space-y-4 ${
          isAdmin
            ? 'bg-[#FFFFFF] border-[#E2E6F0] text-[#1F2937]'
            : 'bg-[#FFFFFF] border-[#D9DEEA] text-[#1F2937]'
        }`}
      >
        <div className="flex items-start justify-between">
          <div
            className={`w-10 h-10 rounded-full flex items-center justify-center flex-shrink-0 ${
              isAdmin
                ? 'bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25'
                : 'bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25'
            }`}
          >
            <AlertTriangle className="w-5 h-5" />
          </div>
          <button
            type="button"
            disabled={isSubmitting}
            onClick={onClose}
            aria-label="Cerrar modal de cancelación"
            className="text-[#6B7280] hover:text-[#070B75] p-1 rounded-lg focus:outline-none"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <div>
          <h3 className={`text-base font-bold ${isAdmin ? 'text-[#070B75]' : 'text-[#070B75]'}`}>
            {isAdmin ? 'Cancelación administrativa de reserva' : '¿Deseas cancelar esta reserva?'}
          </h3>
          <p
            className={`text-xs mt-1 leading-relaxed ${
              isAdmin ? 'text-[#6B7280]' : 'text-[#6B7280]'
            }`}
          >
            Estás a punto de cancelar la reserva en <strong className={isAdmin ? 'text-[#1F2937]' : 'text-[#1F2937]'}>{cubicleName}</strong> para el día{' '}
            <strong className={isAdmin ? 'text-[#1F2937]' : 'text-[#1F2937]'}>{fecha}</strong> ({startTime} - {endTime} hrs)
            {isAdmin && studentName ? (
              <>
                {' '}
                asignada a <strong className="text-[#1F2937]">{studentName}</strong>
              </>
            ) : null}
            . Indica el motivo de la cancelación para mantener trazabilidad.
          </p>
        </div>

        <form onSubmit={handleSubmit} noValidate className="space-y-3.5 text-xs">
          <div>
            <label
              htmlFor="cancel-reason-select"
              className={`block font-semibold mb-1.5 ${
                isAdmin ? 'text-[#070B75]' : 'text-[#1F2937]'
              }`}
            >
              Motivo de cancelación *
            </label>
            <select
              id="cancel-reason-select"
              name="reason"
              data-testid="cancel-reason-select"
              required
              aria-invalid={Boolean(displayError && !reason)}
              value={reason}
              onChange={(e) => {
                setReason(e.target.value);
                setLocalError(null);
              }}
              className="cbk-select w-full px-3 py-2"
            >
              <option value="">{SELECT_PLACEHOLDER_LABEL}</option>
              {reasonsCatalog.map((item) => (
                <option key={item.value} value={item.value}>
                  {item.label}
                </option>
              ))}
            </select>
          </div>

          <div>
            <label
              htmlFor="cancel-note-input"
              className={`block font-semibold mb-1.5 ${
                isAdmin ? 'text-[#070B75]' : 'text-[#1F2937]'
              }`}
            >
              {reason === 'other'
                ? 'Especifique el motivo (obligatorio para "Otro") *'
                : 'Nota adicional (opcional)'}
            </label>
            <textarea
              id="cancel-note-input"
              name="note"
              data-testid="cancel-note-input"
              rows={3}
              required={reason === 'other'}
              maxLength={400}
              placeholder={
                reason === 'other'
                  ? 'Describe brevemente el motivo de la cancelación...'
                  : 'Observación adicional (opcional)...'
              }
              value={note}
              onChange={(e) => {
                setNote(e.target.value);
                setLocalError(null);
              }}
              className={`w-full px-3 py-2 rounded-lg border focus:outline-none focus:ring-2 ${
                isAdmin
                  ? 'bg-[#FFFFFF] border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]'
                  : 'bg-[#FFFFFF] border-[#D9DEEA] text-[#1F2937] placeholder-[#6B7280] focus:ring-[#1C22CF]/20 focus:border-[#1C22CF]'
              }`}
            />
          </div>

          {displayError && (
            <div
              data-testid="cancel-modal-error"
              className={`p-3 rounded-lg border text-xs flex items-center gap-2 ${
                isAdmin
                  ? 'bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626]'
                  : 'bg-[#DC2626]/10 border-[#DC2626]/25 text-[#DC2626]'
              }`}
            >
              <AlertCircle className="w-4 h-4 flex-shrink-0 text-[#DC2626]" />
              <span>{displayError}</span>
            </div>
          )}

          <div className="flex flex-wrap items-center justify-end gap-2.5 pt-2">
            <button
              type="button"
              disabled={isSubmitting}
              onClick={onClose}
              className={`px-4 py-2 rounded-lg text-xs font-semibold transition-colors disabled:opacity-50 ${
                isAdmin
                  ? 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]'
                  : 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA]'
              }`}
            >
              Mantener reserva
            </button>
            <button
              type="submit"
              data-testid="confirm-cancel-reservation-btn"
              disabled={isSubmitting}
              className="inline-flex items-center gap-2 px-4 py-2 rounded-lg text-xs font-semibold text-white bg-[#DC2626] hover:bg-[#B91C1C] transition-colors shadow-sm disabled:opacity-50"
            >
              {isSubmitting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              <span>Sí, cancelar reserva</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}
