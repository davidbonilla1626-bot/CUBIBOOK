import { Lock, LayoutDashboard, Users, Clock } from 'lucide-react';

export default function AdminDashboardPlaceholder() {
  return (
    <div className="space-y-6">
      {/* Banner */}
      <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-6 sm:p-8 shadow-sm">
        <div className="flex items-center gap-3 mb-3">
          <div className="w-10 h-10 rounded-lg bg-[#1C22CF]/10 border border-[#1C22CF]/20 flex items-center justify-center text-[#1C22CF]">
            <Lock className="w-5 h-5" />
          </div>
          <div>
            <h2 className="text-xl font-bold text-[#070B75]">
              Panel Administrativo de CubiBook
            </h2>
            <span className="text-xs text-[#1C22CF] font-medium">
              Ruta aislada: /admin
            </span>
          </div>
        </div>
        <p className="text-[#6B7280] text-sm max-w-2xl">
          Esta sección está arquitectónicamente separada del portal de estudiantes. En las fases correspondientes se incluirá el control de cubículos, aprobación de reservas extraordinarias, reportes y métricas de ocupación.
        </p>
      </div>

      {/* Admin Modules Blueprint */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-5">
        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 shadow-2xs">
          <div className="w-8 h-8 rounded bg-[#1C22CF]/10 text-[#1C22CF] flex items-center justify-center mb-3">
            <LayoutDashboard className="w-4 h-4" />
          </div>
          <h3 className="text-sm font-semibold text-[#070B75]">Gestión de Cubículos</h3>
          <p className="text-xs text-[#6B7280] mt-1">Alta, baja, edición de capacidad y equipamiento.</p>
        </div>

        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 shadow-2xs">
          <div className="w-8 h-8 rounded bg-[#1C22CF]/10 text-[#1C22CF] flex items-center justify-center mb-3">
            <Users className="w-4 h-4" />
          </div>
          <h3 className="text-sm font-semibold text-[#070B75]">Control de Usuarios</h3>
          <p className="text-xs text-[#6B7280] mt-1">Sanciones, límites de reserva y validación de estudiantes.</p>
        </div>

        <div className="bg-[#FFFFFF] rounded-xl border border-[#E2E6F0] p-5 shadow-2xs">
          <div className="w-8 h-8 rounded bg-[#1C22CF]/10 text-[#1C22CF] flex items-center justify-center mb-3">
            <Clock className="w-4 h-4" />
          </div>
          <h3 className="text-sm font-semibold text-[#070B75]">Horarios y Bloqueos</h3>
          <p className="text-xs text-[#6B7280] mt-1">Mantenimiento, días festivos y franjas horarias.</p>
        </div>
      </div>
    </div>
  );
}
