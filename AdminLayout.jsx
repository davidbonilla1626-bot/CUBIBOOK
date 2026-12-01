import React from 'react';
import { Outlet, Link, NavLink, useNavigate, Navigate } from 'react-router-dom';
import {
  ShieldCheck,
  User,
  LogOut,
  LayoutDashboard,
  DoorClosed,
  CalendarCheck2,
  Sparkles,
  Users,
  ScrollText,
  KeyRound,
  Bell,
  AlertTriangle,
  Sliders,
  Ban,
  Lock,
} from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import NotificationBell from '../components/NotificationBell';

const NAV_ITEMS = [
  { name: 'Dashboard', path: '/admin', icon: LayoutDashboard, end: true },
  { name: 'Cubículos', path: '/admin/cubicles', icon: DoorClosed },
  { name: 'Casilleros', path: '/admin/lockers', icon: Lock },
  { name: 'Reservas', path: '/admin/reservations', icon: CalendarCheck2 },
  { name: 'Validar acceso', path: '/admin/validacion', icon: KeyRound },
  { name: 'Recursos', path: '/admin/resources', icon: Sparkles },
  { name: 'Usuarios', path: '/admin/users', icon: Users },
  { name: 'Sanciones', path: '/admin/sanctions', icon: Ban },
  { name: 'Incidencias', path: '/admin/incidents', icon: AlertTriangle },
  { name: 'Reglas del sistema', path: '/admin/settings', icon: Sliders },
  { name: 'Notificaciones', path: '/admin/notifications', icon: Bell },
  { name: 'Auditoría', path: '/admin/logs', icon: ScrollText },
];

export default function AdminLayout() {
  const { logout, user, role, loading } = useAuth();
  const navigate = useNavigate();

  // Defensa en profundidad: Si no está cargando y el rol no es admin, expulsar a /dashboard
  if (!loading && (!user || (role !== 'admin' && role !== 'administrador'))) {
    return (
      <Navigate
        to="/dashboard"
        state={{
          accessDenied: true,
          message: '403 – Acceso denegado: No tienes autorización para acceder al panel administrativo.',
        }}
        replace
      />
    );
  }

  const handleLogout = async () => {
    await logout();
    navigate('/login', { replace: true });
  };

  return (
    <div className="min-h-screen bg-[#F7F8FC] text-[#1F2937] flex flex-col font-sans">
      {/* Top Header */}
      <header className="min-h-16 py-2 bg-[#FFFFFF] border-b border-[#D9DEEA] px-3 sm:px-6 flex items-center justify-between gap-2 shadow-2xs">
        <div className="flex items-center gap-2.5 sm:gap-3 min-w-0 flex-1">
          <div className="w-9 h-9 rounded-lg bg-[#1C22CF]/10 border border-[#1C22CF]/20 flex items-center justify-center text-[#1C22CF] flex-shrink-0">
            <ShieldCheck className="w-5 h-5" />
          </div>
          <div className="min-w-0">
            <h1 className="text-sm sm:text-base font-bold text-[#070B75] tracking-wide flex items-center gap-1.5 flex-wrap">
              <span>CubiBook</span>
              <span className="text-[11px] sm:text-xs font-semibold px-2 py-0.5 rounded-full bg-[#1C22CF]/10 text-[#1C22CF] border border-[#1C22CF]/20">
                Admin Hub
              </span>
            </h1>
            <p className="text-[11px] text-[#6B7280] truncate">
              Portal de Gestión Universitaria ({user?.email || 'Admin'})
            </p>
          </div>
        </div>

        <div className="flex items-center gap-2 sm:gap-3 flex-shrink-0">
          <NotificationBell variant="light" isAdmin={true} />

          <Link
            to="/admin/perfil"
            data-testid="admin-profile-link"
            title="Mi perfil"
            className="inline-flex items-center gap-1.5 text-xs font-semibold text-[#070B75] hover:bg-[#EEF1F8] bg-[#FFFFFF] px-2.5 sm:px-3 py-1.5 rounded-lg transition-colors border border-[#D9DEEA]"
          >
            <User className="w-4 h-4 text-[#1C22CF]" />
            <span className="hidden sm:inline">Perfil</span>
          </Link>

          <button
            type="button"
            onClick={handleLogout}
            title="Cerrar sesión"
            aria-label="Cerrar sesión"
            className="inline-flex items-center gap-1.5 text-xs font-semibold text-[#DC2626] hover:bg-[#DC2626]/15 bg-[#DC2626]/8 px-2.5 sm:px-3 py-1.5 rounded-lg transition-colors border border-[#DC2626]/25"
          >
            <LogOut className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Cerrar sesión</span>
          </button>
        </div>
      </header>

      {/* Navigation Bar / Admin Sidebar Strip */}
      <nav className="bg-[#070B75] border-b border-[#070B75] px-3 sm:px-6 overflow-x-auto shadow-xs">
        <div className="max-w-7xl mx-auto flex items-center gap-1 py-1.5">
          {NAV_ITEMS.map((item) => {
            const Icon = item.icon;
            return (
              <NavLink
                key={item.path}
                to={item.path}
                end={item.end}
                className={({ isActive }) =>
                  `group inline-flex items-center gap-2 px-3 sm:px-3.5 py-2 rounded-lg text-xs font-semibold transition-all whitespace-nowrap ${
                    isActive
                      ? 'bg-[#1C22CF] text-[#FFFFFF] shadow-xs'
                      : 'text-[#DDE2FF] hover:text-[#FFFFFF] hover:bg-white/[0.08]'
                  }`
                }
              >
                {({ isActive }) => (
                  <>
                    <Icon
                      className={`w-4 h-4 transition-colors ${
                        isActive ? 'text-[#FFFFFF]' : 'text-[#BFC7FF] group-hover:text-[#FFFFFF]'
                      }`}
                    />
                    <span>{item.name}</span>
                  </>
                )}
              </NavLink>
            );
          })}
        </div>
      </nav>

      {/* Admin Page Content */}
      <main className="flex-1 p-4 sm:p-6 lg:p-8 max-w-7xl w-full mx-auto min-w-0">
        <Outlet />
      </main>

      {/* Footer */}
      <footer className="py-3 px-6 text-center text-xs text-[#6B7280] border-t border-[#D9DEEA] bg-[#FFFFFF]">
        <p>CubiBook Hub Administrativo — Sistema Universitario de Reserva de Cubículos</p>
      </footer>
    </div>
  );
}
