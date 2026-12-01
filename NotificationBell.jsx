import React, { useState, useEffect, useRef, useCallback } from 'react';
import { Bell } from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import {
  getUserNotifications,
  markNotificationAsRead,
  markAllNotificationsAsRead,
} from '../services/notificationsService';
import NotificationDropdown from './NotificationDropdown';

export default function NotificationBell({ variant = 'light', isAdmin = false }) {
  const { user } = useAuth();
  const [isOpen, setIsOpen] = useState(false);
  const [notifications, setNotifications] = useState([]);
  const [loading, setLoading] = useState(false);
  const containerRef = useRef(null);
  const isDark = variant === 'dark';

  const loadNotifications = useCallback(async () => {
    if (!user?.id) {
      setNotifications([]);
      return;
    }
    setLoading(true);
    const result = await getUserNotifications(user.id, { filter: 'all', limit: 15 });
    if (result.success) {
      setNotifications(result.data || []);
    }
    setLoading(false);
  }, [user?.id]);

  // Cargar al iniciar sesión y suscribirse a actualizaciones locales del sistema
  useEffect(() => {
    loadNotifications();

    const handleUpdate = () => {
      loadNotifications();
    };

    window.addEventListener('cubibook:notifications-updated', handleUpdate);
    return () => {
      window.removeEventListener('cubibook:notifications-updated', handleUpdate);
    };
  }, [loadNotifications]);

  // Cerrar el panel al hacer clic fuera
  useEffect(() => {
    if (!isOpen) return undefined;

    const handleClickOutside = (event) => {
      if (containerRef.current && !containerRef.current.contains(event.target)) {
        setIsOpen(false);
      }
    };

    document.addEventListener('mousedown', handleClickOutside);
    return () => {
      document.removeEventListener('mousedown', handleClickOutside);
    };
  }, [isOpen]);

  const handleToggle = () => {
    const nextState = !isOpen;
    setIsOpen(nextState);
    if (nextState) {
      loadNotifications();
    }
  };

  const handleMarkAsRead = async (notificationId) => {
    if (!user?.id) return;
    // Actualización optimista inmediata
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

  return (
    <div className="relative" ref={containerRef}>
      <button
        id="notification-bell-button"
        data-testid={isAdmin ? 'admin-notification-bell-button' : 'notification-bell-button'}
        type="button"
        onClick={handleToggle}
        title="Centro de notificaciones"
        aria-label="Centro de notificaciones"
        aria-expanded={isOpen}
        className={`relative inline-flex items-center gap-1 p-1.5 rounded-lg transition-colors border focus:outline-none focus:ring-2 ${
          isAdmin || isDark
            ? 'text-[#070B75] hover:text-[#1C22CF] bg-[#FFFFFF] hover:bg-[#EEF1F8] border-[#D9DEEA] focus:ring-[#1C22CF]/30'
            : 'text-[#070B75] hover:text-[#1C22CF] bg-[#FFFFFF] hover:bg-[#EEF1F8] border-[#D9DEEA] focus:ring-[#1C22CF]/30'
        }`}
      >
        <Bell className="w-4 h-4" />
        {unreadCount > 0 && (
          <span
            data-testid="notification-unread-badge"
            className="inline-flex items-center justify-center min-w-[18px] h-[18px] px-1 text-[10px] font-bold text-white bg-[#DC2626] rounded-full shadow-xs"
          >
            {unreadCount > 99 ? '99+' : unreadCount}
          </span>
        )}
      </button>

      {isOpen && (
        <NotificationDropdown
          notifications={notifications}
          unreadCount={unreadCount}
          loading={loading}
          onMarkAsRead={handleMarkAsRead}
          onMarkAllAsRead={handleMarkAllAsRead}
          onClose={() => setIsOpen(false)}
          variant={variant}
          isAdmin={isAdmin}
        />
      )}
    </div>
  );
}
