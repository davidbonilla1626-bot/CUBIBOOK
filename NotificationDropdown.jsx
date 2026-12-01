import React from 'react';
import { Link } from 'react-router-dom';
import { Bell, CheckCheck, ArrowRight, Loader2 } from 'lucide-react';
import NotificationItem from './NotificationItem';

export default function NotificationDropdown({
  notifications = [],
  unreadCount = 0,
  loading = false,
  onMarkAsRead,
  onMarkAllAsRead,
  onClose,
  variant = 'light',
  isAdmin = false,
}) {
  const isAdminTheme = isAdmin || variant === 'dark';
  const viewAllPath = isAdmin ? '/admin/notifications' : '/notificaciones';

  return (
    <div
      data-testid="notification-dropdown-panel"
      className={`fixed inset-x-3 top-16 sm:absolute sm:inset-x-auto sm:top-auto sm:right-0 sm:mt-2 w-auto sm:w-96 max-w-[calc(100vw-1.5rem)] max-h-[80vh] flex flex-col rounded-xl border shadow-xl z-50 overflow-hidden animate-fadeIn ${
        isAdminTheme ? 'bg-[#FFFFFF] border-[#D9DEEA]' : 'bg-[#FFFFFF] border-[#D9DEEA]'
      }`}
      role="dialog"
      aria-label="Centro de notificaciones"
    >
      {/* Encabezado del desplegable */}
      <div
        className={`px-4 py-3 border-b flex items-center justify-between gap-2 ${
          isAdminTheme ? 'bg-[#F3F5FA] border-[#D9DEEA]' : 'bg-[#EEF1F8] border-[#D9DEEA]'
        }`}
      >
        <div className="flex items-center gap-2">
          <Bell className={`w-4 h-4 ${isAdminTheme ? 'text-[#1C22CF]' : 'text-[#1C22CF]'}`} />
          <h3 className={`text-xs sm:text-sm font-bold ${isAdminTheme ? 'text-[#070B75]' : 'text-[#070B75]'}`}>
            Notificaciones
          </h3>
          {unreadCount > 0 && (
            <span
              className={`inline-flex items-center justify-center px-2 py-0.5 text-[10px] font-bold rounded-full border ${
                isAdminTheme
                  ? 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
                  : 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
              }`}
            >
              {unreadCount} sin leer
            </span>
          )}
        </div>

        {unreadCount > 0 && onMarkAllAsRead && (
          <button
            type="button"
            onClick={onMarkAllAsRead}
            className={`inline-flex items-center gap-1 text-[11px] font-semibold hover:underline focus:outline-none ${
              isAdminTheme ? 'text-[#1C22CF] hover:text-[#161BB0]' : 'text-[#1C22CF] hover:text-[#161BB0]'
            }`}
          >
            <CheckCheck className="w-3.5 h-3.5" />
            <span>Marcar todas</span>
          </button>
        )}
      </div>

      {/* Lista de notificaciones recientes */}
      <div
        className={`max-h-80 overflow-y-auto divide-y ${
          isAdminTheme ? 'divide-[#E2E6F0]' : 'divide-[#E2E6F0]'
        }`}
      >
        {loading ? (
          <div className="py-8 px-4 text-center">
            <Loader2
              className={`w-5 h-5 mx-auto animate-spin mb-2 ${
                isAdminTheme ? 'text-[#1C22CF]' : 'text-[#1C22CF]'
              }`}
            />
            <p className="text-xs text-[#6B7280]">Cargando notificaciones...</p>
          </div>
        ) : notifications.length === 0 ? (
          <div className="py-8 px-4 text-center">
            <div
              className={`w-10 h-10 mx-auto rounded-full flex items-center justify-center mb-2 ${
                isAdminTheme ? 'bg-[#EEF1F8] text-[#6B7280]' : 'bg-[#EEF1F8] text-[#6B7280]'
              }`}
            >
              <Bell className="w-5 h-5" />
            </div>
            <p className={`text-xs font-semibold ${isAdminTheme ? 'text-[#1F2937]' : 'text-[#1F2937]'}`}>
              No tienes notificaciones recientes
            </p>
            <p className="text-[11px] text-[#6B7280] mt-0.5">
              {isAdmin
                ? 'Aquí aparecerán los avisos operativos del sistema.'
                : 'Aquí aparecerán los avisos sobre tus reservas.'}
            </p>
          </div>
        ) : (
          notifications.slice(0, 6).map((item) => (
            <NotificationItem
              key={item.id}
              notification={item}
              onMarkAsRead={onMarkAsRead}
              compact
              variant={variant}
            />
          ))
        )}
      </div>

      {/* Pie con acceso a la vista completa */}
      <div
        className={`px-4 py-2.5 border-t flex items-center justify-center ${
          isAdminTheme ? 'bg-[#F3F5FA] border-[#D9DEEA]' : 'bg-[#F7F8FC] border-[#D9DEEA]'
        }`}
      >
        <Link
          to={viewAllPath}
          onClick={onClose}
          className={`inline-flex items-center gap-1.5 text-xs font-semibold transition-colors ${
            isAdminTheme ? 'text-[#1C22CF] hover:text-[#161BB0]' : 'text-[#1C22CF] hover:text-[#161BB0]'
          }`}
        >
          <span>Ver todas las notificaciones</span>
          <ArrowRight className="w-3.5 h-3.5" />
        </Link>
      </div>
    </div>
  );
}
