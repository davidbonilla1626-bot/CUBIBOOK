import React, { useState, useEffect, useCallback } from 'react';
import { NavLink, useNavigate } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import { getUnreadNotificationsCount } from '../services/notificationsService';
import {
  LayoutDashboard,
  Grid3X3,
  CalendarPlus,
  CalendarCheck2,
  Calendar,
  History,
  Bell,
  User,
  LogOut,
  X,
  BookOpenCheck,
  ShieldCheck,
  AlertTriangle
} from 'lucide-react';

const navItems = [
  { name: 'Inicio', path: '/dashboard', icon: LayoutDashboard },
  { name: 'Cubículos', path: '/cubiculos', icon: Grid3X3 },
  { name: 'Reservar', path: '/reservar', icon: CalendarPlus },
  { name: 'Mis reservas', path: '/mis-reservas', icon: CalendarCheck2 },
  { name: 'Calendario', path: '/calendario', icon: Calendar },
  { name: 'Historial', path: '/historial', icon: History },
  { name: 'Mis incidencias', path: '/incidencias', icon: AlertTriangle },
  { name: 'Notificaciones', path: '/notificaciones', icon: Bell },
];

export default function Sidebar({ isOpen, onClose }) {
  const { user, profile, role, logout } = useAuth();
  const navigate = useNavigate();
  const [unreadCount, setUnreadCount] = useState(0);

  const refreshUnreadCount = useCallback(async () => {
    if (!user?.id) {
      setUnreadCount(0);
      return;
    }
    const res = await getUnreadNotificationsCount(user.id);
    if (res.success) {
      setUnreadCount(res.count);
    }
  }, [user?.id]);

  useEffect(() => {
    refreshUnreadCount();
    window.addEventListener('cubibook:notifications-updated', refreshUnreadCount);
    return () => {
      window.removeEventListener('cubibook:notifications-updated', refreshUnreadCount);
    };
  }, [refreshUnreadCount]);

  const handleLogout = async () => {
    await logout();
    navigate('/login');
  };

  // Determinar iniciales para el avatar
  const getInitials = () => {
    if (profile?.nombre) {
      const parts = profile.nombre.trim().split(' ');
      if (parts.length >= 2) {
        return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
      }
      return profile.nombre.substring(0, 2).toUpperCase();
    }
    if (user?.email) {
      return user.email.substring(0, 2).toUpperCase();
    }
    return 'CB';
  };

  const displayName = profile?.nombres ? `${profile.nombres} ${profile.apellidos || ''}`.trim() : (profile?.nombre || user?.email?.split('@')[0] || 'Estudiante');
  const displaySubtitle = profile?.carrera || profile?.carnet || user?.email || 'Portal Académico';
  const isAdministrator = role === 'admin' || role === 'administrador';

  return (
    <>
      {/* Mobile backdrop overlay */}
      {isOpen && (
        <div
          className="fixed inset-0 z-40 bg-[#070B75]/30 backdrop-blur-sm lg:hidden transition-opacity"
          onClick={onClose}
          aria-hidden="true"
        />
      )}

      {/* Sidebar container */}
      <aside
        className={`
          fixed top-0 bottom-0 left-0 z-50 w-64 bg-[#070B75] text-white flex flex-col justify-between
          transition-transform duration-300 ease-in-out shadow-xl lg:shadow-none lg:static lg:translate-x-0
          ${isOpen ? 'translate-x-0' : '-translate-x-full'}
        `}
      >
        {/* Top brand header */}
        <div>
          <div className="h-16 flex items-center justify-between px-6 border-b border-white/10">
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-lg bg-[#1C22CF] flex items-center justify-center text-white ring-1 ring-white/20 shadow-sm">
                <BookOpenCheck className="w-6 h-6 text-white" />
              </div>
              <div>
                <span className="text-xl font-bold tracking-tight text-white flex items-center gap-1">
                  Cubi<span className="text-[#BFC7FF]">Book</span>
                </span>
                <span className="block text-[10px] text-[#BFC7FF] font-medium tracking-wider uppercase">
                  Portal Universitario
                </span>
              </div>
            </div>

            {/* Mobile close button */}
            <button
              type="button"
              onClick={onClose}
              className="p-1.5 rounded-lg text-[#DDE2FF] hover:text-white hover:bg-white/[0.08] lg:hidden focus:outline-none"
              aria-label="Cerrar menú"
            >
              <X className="w-5 h-5" />
            </button>
          </div>

          {/* Navigation Links */}
          <div className="px-4 py-6">
            <p className="px-3 mb-2 text-[11px] font-semibold tracking-wider text-[#BFC7FF]/80 uppercase">
              Menú Principal
            </p>
            <nav className="space-y-1.5">
              {navItems.map((item) => {
                const IconComponent = item.icon;
                return (
                  <NavLink
                    key={item.path}
                    to={item.path}
                    onClick={() => {
                      if (window.innerWidth < 1024) onClose();
                    }}
                    className={({ isActive }) => `
                      flex items-center gap-3.5 px-3.5 py-2.5 rounded-lg text-sm font-medium transition-all duration-200
                      ${
                        isActive
                          ? 'bg-[#1C22CF] text-[#FFFFFF] shadow-sm font-semibold'
                          : 'text-[#DDE2FF] hover:text-[#FFFFFF] hover:bg-white/[0.08]'
                      }
                    `}
                  >
                    {({ isActive }) => (
                      <>
                        <IconComponent
                          className={`w-5 h-5 transition-colors ${
                            isActive ? 'text-[#FFFFFF]' : 'text-[#BFC7FF]'
                          }`}
                        />
                        <span>{item.name}</span>
                        {item.name === 'Notificaciones' && unreadCount > 0 && (
                          <span className="ml-auto inline-flex items-center justify-center min-w-[20px] px-1.5 py-0.5 text-[10px] font-bold bg-[#DC2626] text-white rounded-full">
                            {unreadCount > 99 ? '99+' : unreadCount}
                          </span>
                        )}
                      </>
                    )}
                  </NavLink>
                );
              })}
            </nav>
          </div>
        </div>

        {/* Bottom account section */}
        <div className="p-4 border-t border-white/10">
          <div className="space-y-1">
            <NavLink
              to="/perfil"
              onClick={() => {
                if (window.innerWidth < 1024) onClose();
              }}
              className={({ isActive }) => `
                flex items-center gap-3.5 px-3.5 py-2.5 rounded-lg text-sm font-medium transition-colors
                ${
                  isActive
                    ? 'bg-[#1C22CF] text-[#FFFFFF] shadow-sm font-semibold'
                    : 'text-[#DDE2FF] hover:text-[#FFFFFF] hover:bg-white/[0.08]'
                }
              `}
            >
              {({ isActive }) => (
                <>
                  <User className={`w-5 h-5 ${isActive ? 'text-[#FFFFFF]' : 'text-[#BFC7FF]'}`} />
                  <span>Perfil</span>
                </>
              )}
            </NavLink>

            {/* Botón funcional de Cerrar Sesión (HU006) */}
            <button
              id="sidebar-logout-button"
              type="button"
              onClick={handleLogout}
              className="w-full flex items-center gap-3.5 px-3.5 py-2.5 rounded-lg text-sm font-medium text-rose-300/90 hover:text-rose-200 hover:bg-rose-500/10 transition-colors text-left focus:outline-none"
            >
              <LogOut className="w-5 h-5 text-rose-400" />
              <span>Cerrar sesión</span>
            </button>
          </div>

          {/* User authenticated info card */}
          <div className="mt-4 pt-3 border-t border-white/10 flex items-center gap-3 px-2">
            <div className={`w-8 h-8 rounded-full flex items-center justify-center text-xs font-bold text-white border ${
              isAdministrator ? 'bg-amber-600/40 border-amber-400/40' : 'bg-[#1C22CF] border-white/20'
            }`}>
              {getInitials()}
            </div>
            <div className="truncate flex-1">
              <div className="flex items-center gap-1.5">
                <p className="text-xs font-semibold text-white truncate">{displayName}</p>
              </div>
              <p className="text-[10px] text-[#DDE2FF]/80 truncate">{displaySubtitle}</p>
            </div>
            <span className={`text-[9px] font-extrabold uppercase px-1.5 py-0.5 rounded border ${
              isAdministrator ? 'bg-amber-500/20 text-amber-300 border-amber-400/30' : 'bg-[#1C22CF] text-white border-white/20'
            }`}>
              {role || 'ESTUDIANTE'}
            </span>
          </div>
        </div>
      </aside>
    </>
  );
}
