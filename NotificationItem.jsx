import React from 'react';
import { Link, useInRouterContext } from 'react-router-dom';
import {
  CalendarPlus,
  CheckCircle2,
  XCircle,
  Clock,
  Info,
  Check,
  AlertTriangle,
  ShieldAlert,
  ArrowRight,
} from 'lucide-react';
import {
  NOTIFICATION_TYPES,
  normalizeNotificationType,
  resolveNotificationTargetPath,
} from '../services/notificationsService';

/**
 * Formatea fecha y hora de created_at para mostrar en la notificación
 */
export function formatNotificationDateTime(isoString) {
  if (!isoString) return '';
  try {
    const date = new Date(isoString);
    if (Number.isNaN(date.getTime())) return isoString;
    return new Intl.DateTimeFormat('es-ES', {
      day: '2-digit',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
    }).format(date);
  } catch {
    return isoString;
  }
}

/**
 * Configuración visual por tipo de notificación conservando la paleta de CubiBook
 */
function getNotificationVisuals(type, isDark = false) {
  const normalized = normalizeNotificationType(type);

  switch (normalized) {
    case NOTIFICATION_TYPES.RESERVATION_CREATED:
    case NOTIFICATION_TYPES.ADMIN_RESERVATION_CREATED:
      return {
        icon: CalendarPlus,
        iconBg: isDark
          ? 'bg-[#2563EB]/10 text-[#2563EB] border-[#2563EB]/25'
          : 'bg-[#EEF1F8] text-[#1C22CF] border-[#D9DEEA]',
        badgeText:
          normalized === NOTIFICATION_TYPES.ADMIN_RESERVATION_CREATED
            ? 'Nueva reserva'
            : 'Reserva creada',
        badgeClass: isDark
          ? 'bg-[#2563EB]/10 text-[#2563EB] border-[#2563EB]/25'
          : 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]',
      };
    case NOTIFICATION_TYPES.RESERVATION_CONFIRMED:
    case NOTIFICATION_TYPES.WAITLIST_AVAILABLE:
      return {
        icon: CheckCircle2,
        iconBg: isDark
          ? 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25'
          : 'bg-emerald-50 text-emerald-700 border-emerald-200',
        badgeText:
          normalized === NOTIFICATION_TYPES.WAITLIST_AVAILABLE
            ? 'Cupo disponible'
            : 'Confirmación',
        badgeClass: isDark
          ? 'bg-[#16A34A]/10 text-[#16A34A] border-[#16A34A]/25'
          : 'bg-emerald-50 text-emerald-700 border-emerald-200',
      };
    case NOTIFICATION_TYPES.RESERVATION_CANCELLED:
    case NOTIFICATION_TYPES.ADMIN_RESERVATION_CANCELLED:
      return {
        icon: XCircle,
        iconBg: isDark
          ? 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25'
          : 'bg-rose-50 text-rose-600 border-rose-200',
        badgeText:
          normalized === NOTIFICATION_TYPES.ADMIN_RESERVATION_CANCELLED
            ? 'Cancelación estudiante'
            : 'Cancelación',
        badgeClass: isDark
          ? 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25'
          : 'bg-rose-50 text-rose-700 border-rose-200',
      };
    case NOTIFICATION_TYPES.ADMIN_NO_SHOW:
    case NOTIFICATION_TYPES.ADMIN_LOCKER_MAINTENANCE_CONFLICT:
      return {
        icon: AlertTriangle,
        iconBg: isDark
          ? 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25'
          : 'bg-amber-50 text-amber-700 border-amber-200',
        badgeText:
          normalized === NOTIFICATION_TYPES.ADMIN_LOCKER_MAINTENANCE_CONFLICT
            ? 'Conflicto casillero'
            : 'No-Show',
        badgeClass: isDark
          ? 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25'
          : 'bg-amber-50 text-amber-700 border-amber-200',
      };
    case NOTIFICATION_TYPES.ADMIN_LOCKER_CAPACITY_SHORTAGE:
      return {
        icon: ShieldAlert,
        iconBg: 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25',
        badgeText: 'Atención casilleros',
        badgeClass: 'bg-[#DC2626]/10 text-[#DC2626] border-[#DC2626]/25',
      };
    case NOTIFICATION_TYPES.ADMIN_LOCKER_REASSIGNED:
      return {
        icon: CheckCircle2,
        iconBg: 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20',
        badgeText: 'Casillero reasignado',
        badgeClass: 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20',
      };
    case NOTIFICATION_TYPES.ADMIN_RESTRICTION_CREATED:
      return {
        icon: ShieldAlert,
        iconBg: isDark
          ? 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
          : 'bg-purple-50 text-purple-700 border-purple-200',
        badgeText: 'Restricción HU023',
        badgeClass: isDark
          ? 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
          : 'bg-purple-50 text-purple-700 border-purple-200',
      };
    case NOTIFICATION_TYPES.RESERVATION_REMINDER:
    case NOTIFICATION_TYPES.WAITLIST_EXPIRED:
      return {
        icon: Clock,
        iconBg: isDark
          ? 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25'
          : 'bg-amber-50 text-amber-700 border-amber-200',
        badgeText:
          normalized === NOTIFICATION_TYPES.WAITLIST_EXPIRED
            ? 'Lista de espera'
            : 'Recordatorio',
        badgeClass: isDark
          ? 'bg-[#D97706]/10 text-[#D97706] border-[#D97706]/25'
          : 'bg-amber-50 text-amber-700 border-amber-200',
      };
    case NOTIFICATION_TYPES.SYSTEM:
    default:
      return {
        icon: Info,
        iconBg: isDark
          ? 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]'
          : 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]',
        badgeText: 'Sistema',
        badgeClass: isDark
          ? 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]'
          : 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]',
      };
  }
}

export default function NotificationItem({
  notification,
  onMarkAsRead,
  compact = false,
  variant = 'light',
}) {
  if (!notification) return null;

  const isDark = variant === 'dark';
  const inRouter = useInRouterContext();
  const isRead = Boolean(notification.read ?? notification.leida);
  const title = notification.title ?? notification.titulo ?? 'Notificación';
  const message = notification.message ?? notification.mensaje ?? '';
  const visuals = getNotificationVisuals(notification.type || notification.tipo, isDark);
  const IconComponent = visuals.icon;
  const targetPath = notification.targetPath || resolveNotificationTargetPath(notification);

  const handleItemClick = () => {
    if (!isRead && onMarkAsRead) {
      onMarkAsRead(notification.id);
    }
  };

  return (
    <div
      data-testid={`notification-item-${notification.id}`}
      onClick={handleItemClick}
      role="button"
      tabIndex={0}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          handleItemClick();
        }
      }}
      className={`group relative transition-colors text-left ${
        compact
          ? isDark
            ? `px-4 py-3 border-b border-[#E2E6F0] last:border-b-0 ${
                isRead ? 'bg-[#FFFFFF] hover:bg-[#F7F8FC]' : 'bg-[#EEF1F8]/70 hover:bg-[#EEF1F8]'
              }`
            : `px-4 py-3 border-b border-[#E2E6F0] last:border-b-0 ${
                isRead ? 'bg-[#FFFFFF] hover:bg-[#F7F8FC]' : 'bg-[#EEF1F8]/70 hover:bg-[#EEF1F8]'
              }`
          : isDark
          ? `p-4 sm:p-5 rounded-xl border shadow-xs ${
              isRead
                ? 'bg-[#FFFFFF] border-[#E2E6F0] hover:border-[#D9DEEA]'
                : 'bg-[#FFFFFF] border-[#1C22CF]/30 border-l-4 border-l-[#1C22CF] hover:border-[#1C22CF]/50'
            }`
          : `p-4 sm:p-5 rounded-xl border shadow-xs ${
              isRead
                ? 'bg-[#FFFFFF] border-[#E2E6F0] hover:border-[#D9DEEA]'
                : 'bg-[#FFFFFF] border-[#1C22CF]/30 border-l-4 border-l-[#1C22CF] hover:border-[#1C22CF]/50'
            }`
      } ${!isRead ? 'cursor-pointer' : 'cursor-default'}`}
    >
      <div className="flex items-start gap-3.5">
        {/* Icono por tipo */}
        <div
          className={`w-9 h-9 rounded-lg border flex items-center justify-center flex-shrink-0 mt-0.5 ${visuals.iconBg}`}
        >
          <IconComponent className="w-4 h-4" />
        </div>

        {/* Contenido principal */}
        <div className="flex-1 min-w-0">
          <div className="flex items-start justify-between gap-2">
            <div className="flex items-center gap-2 flex-wrap">
              <h4
                className={`text-xs sm:text-sm ${
                  isDark
                    ? isRead
                      ? 'font-semibold text-[#1F2937]'
                      : 'font-bold text-[#070B75]'
                    : isRead
                    ? 'font-semibold text-[#1F2937]'
                    : 'font-bold text-[#070B75]'
                }`}
              >
                {title}
              </h4>
              {!compact && (
                <span
                  className={`inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-semibold border ${visuals.badgeClass}`}
                >
                  {visuals.badgeText}
                </span>
              )}
            </div>

            {/* Indicador de estado leído / no leído */}
            <div className="flex items-center gap-1.5 flex-shrink-0">
              {!isRead ? (
                <span
                  className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold border ${
                    isDark
                      ? 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
                      : 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
                  }`}
                  title="No leída"
                >
                  <span className={`w-1.5 h-1.5 rounded-full ${isDark ? 'bg-[#1C22CF]' : 'bg-[#1C22CF]'}`}></span>
                  <span>Nueva</span>
                </span>
              ) : (
                !compact && (
                  <span className="inline-flex items-center gap-1 text-[11px] text-[#6B7280] font-medium">
                    <Check className="w-3 h-3" />
                    <span>Leída</span>
                  </span>
                )
              )}
            </div>
          </div>

          <p
            className={`mt-1 text-xs leading-relaxed ${
              isDark
                ? isRead
                  ? 'text-[#6B7280]'
                  : 'text-[#1F2937] font-medium'
                : isRead
                ? 'text-[#6B7280]'
                : 'text-[#1F2937] font-medium'
            } ${compact ? 'line-clamp-2' : ''}`}
          >
            {message}
          </p>

          <div className="mt-2 flex items-center justify-between gap-2 flex-wrap">
            <span className="text-[11px] text-[#6B7280] font-medium">
              {formatNotificationDateTime(notification.created_at)}
            </span>

            <div className="flex items-center gap-3">
              {targetPath && (
                inRouter ? (
                  <Link
                    to={targetPath}
                    data-testid={`notification-entity-link-${notification.id}`}
                    onClick={(e) => {
                      e.stopPropagation();
                      if (!isRead && onMarkAsRead) {
                        onMarkAsRead(notification.id);
                      }
                    }}
                    className={`inline-flex items-center gap-1 text-[11px] font-semibold hover:underline ${
                      isDark ? 'text-[#1C22CF] hover:text-[#161BB0]' : 'text-[#1C22CF] hover:text-[#161BB0]'
                    }`}
                  >
                    <span>Ver detalle</span>
                    <ArrowRight className="w-3 h-3" />
                  </Link>
                ) : (
                  <a
                    href={targetPath}
                    data-testid={`notification-entity-link-${notification.id}`}
                    onClick={(e) => {
                      e.stopPropagation();
                      if (!isRead && onMarkAsRead) {
                        onMarkAsRead(notification.id);
                      }
                    }}
                    className={`inline-flex items-center gap-1 text-[11px] font-semibold hover:underline ${
                      isDark ? 'text-[#1C22CF] hover:text-[#161BB0]' : 'text-[#1C22CF] hover:text-[#161BB0]'
                    }`}
                  >
                    <span>Ver detalle</span>
                    <ArrowRight className="w-3 h-3" />
                  </a>
                )
              )}

              {!isRead && onMarkAsRead && (
                <button
                  type="button"
                  data-testid={`mark-read-btn-${notification.id}`}
                  onClick={(e) => {
                    e.stopPropagation();
                    onMarkAsRead(notification.id);
                  }}
                  className={`inline-flex items-center gap-1 text-[11px] font-semibold hover:underline focus:outline-none ${
                    isDark ? 'text-[#1C22CF] hover:text-[#070B75]' : 'text-[#1C22CF] hover:text-[#161BB0]'
                  }`}
                >
                  <Check className="w-3 h-3" />
                  <span>Marcar como leída</span>
                </button>
              )}
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}
