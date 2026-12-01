import React, { useState, useEffect, useCallback } from 'react';
import { useAuth } from '../context/AuthContext';
import {
  getUserNotifications,
  markNotificationAsRead,
  markAllNotificationsAsRead,
} from '../services/notificationsService';
import NotificationItem from '../components/NotificationItem';
import {
  Bell,
  CheckCheck,
  Loader2,
  AlertCircle,
  RefreshCw,
} from 'lucide-react';

export default function NotificationsPage({ isAdmin = false, variant = 'light' }) {
  const { user } = useAuth();
  const [notifications, setNotifications] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [activeFilter, setActiveFilter] = useState('all'); // 'all' | 'unread' | 'read'
  const isDark = variant === 'dark' || isAdmin;

  const fetchNotifications = useCallback(async () => {
    if (!user?.id) return;
    setLoading(true);
    setError(null);

    const result = await getUserNotifications(user.id, { filter: 'all', limit: 100 });
    if (!result.success) {
      setError(result.error);
    } else {
      setNotifications(result.data || []);
    }
    setLoading(false);
  }, [user?.id]);

  useEffect(() => {
    fetchNotifications();

    const handleUpdate = () => {
      fetchNotifications();
    };
    window.addEventListener('cubibook:notifications-updated', handleUpdate);
    return () => {
      window.removeEventListener('cubibook:notifications-updated', handleUpdate);
    };
  }, [fetchNotifications]);

  const handleMarkAsRead = async (notificationId) => {
    if (!user?.id) return;
    setNotifications((prev) =>
      prev.map((n) => (n.id === notificationId ? { ...n, read: true, leida: true } : n))
    );
    await markNotificationAsRead(notificationId, user.id);
  };

  const handleMarkAllAsRead = async () => {
    if (!user?.id) return;
    setNotifications((prev) => prev.map((n) => ({ ...n, read: true, leida: true })));
    await markAllNotificationsAsRead(user.id);
  };

  const unreadCount = notifications.filter((n) => !(n.read ?? n.leida)).length;
  const readCount = notifications.length - unreadCount;

  const filteredNotifications = notifications.filter((n) => {
    const isRead = Boolean(n.read ?? n.leida);
    if (activeFilter === 'unread') return !isRead;
    if (activeFilter === 'read') return isRead;
    return true;
  });

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Header Banner */}
      <div
        className={`rounded-xl border p-6 sm:p-8 shadow-sm ${
          isDark ? 'bg-[#FFFFFF] border-[#E2E6F0]' : 'bg-[#FFFFFF] border-[#E2E6F0]'
        }`}
      >
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div className="flex items-center gap-4">
            <div
              className={`w-12 h-12 rounded-xl border flex items-center justify-center flex-shrink-0 ${
                isDark
                  ? 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
                  : 'bg-[#EEF1F8] text-[#1C22CF] border-[#D9DEEA]'
              }`}
            >
              <Bell className="w-6 h-6" />
            </div>
            <div>
              <h1
                className={`text-xl sm:text-2xl font-bold tracking-tight ${
                  isDark ? 'text-[#070B75]' : 'text-[#070B75]'
                }`}
              >
                {isAdmin ? 'Centro de Notificaciones Administrativas' : 'Centro de Notificaciones'}
              </h1>
              <p className={`mt-1 text-xs sm:text-sm ${isDark ? 'text-[#6B7280]' : 'text-[#6B7280]'}`}>
                {isAdmin
                  ? 'Alertas operativas sobre nuevas reservas, cancelaciones de estudiantes, inasistencias (No-Show) y restricciones automáticas.'
                  : 'Avisos sobre tus reservas creadas, confirmaciones, cancelaciones y comunicados de biblioteca.'}
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2.5 self-start sm:self-auto">
            {unreadCount > 0 && (
              <button
                type="button"
                data-testid="mark-all-notifications-read-btn"
                onClick={handleMarkAllAsRead}
                className={`inline-flex items-center gap-1.5 px-3.5 py-2 text-white text-xs font-semibold rounded-lg transition-colors shadow-xs ${
                  isDark
                    ? 'bg-[#1C22CF] hover:bg-[#161BB0]'
                    : 'bg-[#1C22CF] hover:bg-[#161BB0]'
                }`}
              >
                <CheckCheck className="w-3.5 h-3.5 text-white/90" />
                <span>Marcar todas como leídas</span>
              </button>
            )}

            <button
              type="button"
              onClick={fetchNotifications}
              className={`inline-flex items-center gap-1.5 px-3 py-2 border text-xs font-semibold rounded-lg transition-colors ${
                isDark
                  ? 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]'
                  : 'bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]'
              }`}
              title="Actualizar notificaciones"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${isDark ? 'text-[#1C22CF]' : 'text-[#1C22CF]'}`} />
              <span>Actualizar</span>
            </button>
          </div>
        </div>

        {/* Barra de Filtros: Todas / No leídas / Leídas */}
        <div
          className={`mt-6 pt-4 border-t flex flex-wrap items-center justify-between gap-3 ${
            isDark ? 'border-[#E2E6F0]' : 'border-[#E2E6F0]'
          }`}
        >
          <div
            className={`inline-flex items-center gap-1.5 p-1 rounded-lg border ${
              isDark ? 'bg-[#EEF1F8] border-[#D9DEEA]' : 'bg-[#EEF1F8] border-[#D9DEEA]'
            }`}
          >
            <button
              type="button"
              onClick={() => setActiveFilter('all')}
              className={`px-3 py-1.5 rounded-md text-xs font-semibold transition-colors ${
                activeFilter === 'all'
                  ? isDark
                    ? 'bg-[#1C22CF] text-white shadow-xs'
                    : 'bg-[#1C22CF] text-white shadow-xs'
                  : isDark
                  ? 'text-[#6B7280] hover:text-[#070B75]'
                  : 'text-[#6B7280] hover:text-[#070B75]'
              }`}
            >
              Todas ({notifications.length})
            </button>
            <button
              type="button"
              onClick={() => setActiveFilter('unread')}
              className={`px-3 py-1.5 rounded-md text-xs font-semibold transition-colors ${
                activeFilter === 'unread'
                  ? isDark
                    ? 'bg-[#1C22CF] text-white shadow-xs'
                    : 'bg-[#1C22CF] text-white shadow-xs'
                  : isDark
                  ? 'text-[#6B7280] hover:text-[#070B75]'
                  : 'text-[#6B7280] hover:text-[#070B75]'
              }`}
            >
              No leídas ({unreadCount})
            </button>
            <button
              type="button"
              onClick={() => setActiveFilter('read')}
              className={`px-3 py-1.5 rounded-md text-xs font-semibold transition-colors ${
                activeFilter === 'read'
                  ? isDark
                    ? 'bg-[#1C22CF] text-white shadow-xs'
                    : 'bg-[#1C22CF] text-white shadow-xs'
                  : isDark
                  ? 'text-[#6B7280] hover:text-[#070B75]'
                  : 'text-[#6B7280] hover:text-[#070B75]'
              }`}
            >
              Leídas ({readCount})
            </button>
          </div>

          <span className="text-xs text-[#6B7280] font-medium">
            Ordenadas de la más reciente a la más antigua
          </span>
        </div>
      </div>

      {/* Estado de Carga */}
      {loading && (
        <div
          className={`rounded-xl border p-12 text-center shadow-sm ${
            isDark ? 'bg-[#FFFFFF] border-[#E2E6F0]' : 'bg-[#FFFFFF] border-[#E2E6F0]'
          }`}
        >
          <Loader2
            className={`w-8 h-8 mx-auto animate-spin mb-3 ${
              isDark ? 'text-[#1C22CF]' : 'text-[#1C22CF]'
            }`}
          />
          <p className={`text-sm font-semibold ${isDark ? 'text-[#070B75]' : 'text-[#070B75]'}`}>
            Cargando notificaciones...
          </p>
          <p className="text-xs text-[#6B7280] mt-1">Consultando tu bandeja personal en Supabase</p>
        </div>
      )}

      {/* Estado de Error */}
      {!loading && error && (
        <div
          className={`rounded-xl border p-8 text-center shadow-sm max-w-lg mx-auto ${
            isDark
              ? 'bg-[#FFFFFF] border-[#DC2626]/30 text-[#1F2937]'
              : 'bg-[#FFFFFF] border-[#DC2626]/30 text-[#1F2937]'
          }`}
        >
          <div className="w-12 h-12 mx-auto rounded-full bg-[#DC2626]/10 text-[#DC2626] border border-[#DC2626]/25 flex items-center justify-center mb-3">
            <AlertCircle className="w-6 h-6" />
          </div>
          <h3 className={`text-base font-bold ${isDark ? 'text-[#070B75]' : 'text-[#070B75]'}`}>
            No fue posible cargar tus notificaciones
          </h3>
          <p className="text-xs text-[#6B7280] mt-1 mb-5">{error}</p>
          <button
            type="button"
            onClick={fetchNotifications}
            className={`inline-flex items-center gap-2 px-4 py-2 text-white text-xs font-semibold rounded-lg transition-colors shadow-sm ${
              isDark ? 'bg-[#1C22CF] hover:bg-[#161BB0]' : 'bg-[#1C22CF] hover:bg-[#161BB0]'
            }`}
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Reintentar</span>
          </button>
        </div>
      )}

      {/* Estado Vacío */}
      {!loading && !error && filteredNotifications.length === 0 && (
        <div
          className={`rounded-xl border p-10 text-center shadow-sm max-w-md mx-auto my-6 ${
            isDark ? 'bg-[#FFFFFF] border-[#E2E6F0]' : 'bg-[#FFFFFF] border-[#E2E6F0]'
          }`}
        >
          <div
            className={`w-14 h-14 mx-auto rounded-full border flex items-center justify-center mb-4 ${
              isDark
                ? 'bg-[#1C22CF]/10 text-[#1C22CF] border-[#1C22CF]/20'
                : 'bg-[#EEF1F8] text-[#1C22CF] border-[#D9DEEA]'
            }`}
          >
            <Bell className="w-7 h-7" />
          </div>
          <h3 className={`text-base sm:text-lg font-bold ${isDark ? 'text-[#070B75]' : 'text-[#070B75]'}`}>
            {activeFilter === 'unread'
              ? 'No tienes notificaciones sin leer'
              : activeFilter === 'read'
              ? 'No tienes notificaciones leídas'
              : 'No tienes notificaciones registradas'}
          </h3>
          <p className="text-xs text-[#6B7280] mt-1">
            {activeFilter === 'unread'
              ? 'Estás al día con todos los avisos.'
              : isAdmin
              ? 'Cuando ocurran eventos operativos relevantes recibirás un aviso aquí.'
              : 'Cuando realices, confirmes o canceles una reserva recibirás un aviso aquí.'}
          </p>
        </div>
      )}

      {/* Lista de Notificaciones */}
      {!loading && !error && filteredNotifications.length > 0 && (
        <div className="space-y-3">
          {filteredNotifications.map((notification) => (
            <NotificationItem
              key={notification.id}
              notification={notification}
              onMarkAsRead={handleMarkAsRead}
              variant={isDark ? 'dark' : 'light'}
            />
          ))}
        </div>
      )}
    </div>
  );
}
