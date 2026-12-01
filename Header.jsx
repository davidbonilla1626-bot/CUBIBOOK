import React from 'react';
import { useNavigate } from 'react-router-dom';
import { useAuth } from '../context/AuthContext';
import { Menu, Building, Calendar, ShieldCheck, UserCheck, LogOut } from 'lucide-react';
import NotificationBell from './NotificationBell';

export default function Header({ onMenuClick }) {
  const { profile, role, user, logout } = useAuth();
  const navigate = useNavigate();

  const handleLogout = async () => {
    await logout();
    navigate('/login', { replace: true });
  };

  // Format current academic date indicator
  const todayFormatted = new Intl.DateTimeFormat('es-ES', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    year: 'numeric'
  }).format(new Date());

  const capitalizedDate = todayFormatted.charAt(0).toUpperCase() + todayFormatted.slice(1);
  const isAdministrator = role === 'administrador';
  const shortName = profile?.nombre?.split(' ')[0] || user?.email?.split('@')[0] || 'Usuario';

  return (
    <header className="h-16 bg-[#FFFFFF] border-b border-[#D9DEEA] sticky top-0 z-30 flex items-center justify-between gap-2 px-3 sm:px-6 lg:px-8 shadow-xs">
      <div className="flex items-center gap-2 sm:gap-3 min-w-0 flex-1">
        {/* Mobile menu toggle */}
        <button
          type="button"
          onClick={onMenuClick}
          className="p-2 rounded-lg text-[#070B75] hover:text-[#1C22CF] hover:bg-[#EEF1F8] lg:hidden focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 flex-shrink-0 transition-colors"
          aria-label="Abrir menú"
        >
          <Menu className="w-5 h-5" />
        </button>

        {/* Campus indicator */}
        <div className="flex items-center gap-2 text-[#1F2937] min-w-0">
          <div className="hidden sm:flex items-center gap-1.5 px-2.5 py-1 bg-[#EEF1F8] rounded-md text-xs font-semibold text-[#070B75] border border-[#D9DEEA] flex-shrink-0">
            <Building className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Biblioteca Central</span>
          </div>
          <span className="hidden sm:inline text-[#D9DEEA]">|</span>
          <span className="text-xs sm:text-sm font-medium text-[#6B7280] truncate">
            Módulo de Consulta y Reserva
          </span>
        </div>
      </div>

      {/* Right side info */}
      <div className="flex items-center gap-1.5 sm:gap-3 flex-shrink-0">
        <div className="hidden md:flex items-center gap-2 text-xs font-medium text-[#6B7280] bg-[#F7F8FC] px-3 py-1.5 rounded-md border border-[#D9DEEA]">
          <Calendar className="w-3.5 h-3.5 text-[#1C22CF]" />
          <span>{capitalizedDate}</span>
        </div>

        <div className="flex items-center gap-1.5 sm:gap-2 pl-1.5 sm:pl-2 border-l border-[#D9DEEA]">
          <NotificationBell />

          <span className={`inline-flex items-center gap-1.5 px-2 sm:px-2.5 py-1 rounded-full text-xs font-semibold border ${
            isAdministrator
              ? 'bg-amber-50 text-amber-800 border-amber-200'
              : 'bg-[#EEF1F8] text-[#070B75] border-[#D9DEEA]'
          }`}>
            {isAdministrator ? (
              <ShieldCheck className="w-3.5 h-3.5 text-amber-600 flex-shrink-0" />
            ) : (
              <UserCheck className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
            )}
            <span className="max-w-[85px] sm:max-w-none truncate">{shortName}</span>
            <span className="hidden sm:inline">({role || 'Estudiante'})</span>
          </span>

          <button
            id="header-logout-button"
            type="button"
            onClick={handleLogout}
            title="Cerrar sesión"
            className="p-1.5 text-[#6B7280] hover:text-[#DC2626] hover:bg-[#DC2626]/10 rounded-lg transition-colors border border-transparent hover:border-[#DC2626]/25 focus:outline-none"
            aria-label="Cerrar sesión"
          >
            <LogOut className="w-4 h-4" />
          </button>
        </div>
      </div>
    </header>
  );
}
