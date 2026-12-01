import React, { useState } from 'react';
import { Outlet, Navigate } from 'react-router-dom';
import Sidebar from '../components/Sidebar';
import Header from '../components/Header';
import CubiBookAI from '../components/ai/CubiBookAI';
import { useAuth } from '../context/AuthContext';

export default function MainLayout() {
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);
  const { role, loading } = useAuth();
  const normRole = String(role || '').toLowerCase().trim();

  // Defensa en profundidad: el layout de estudiante es exclusivo para cuentas student
  if (!loading && (normRole === 'admin' || normRole === 'administrador')) {
    return <Navigate to="/admin" replace />;
  }

  return (
    <div className="min-h-screen bg-[#F7F8FC] flex text-[#1F2937] antialiased">
      {/* Sidebar Navigation */}
      <Sidebar
        isOpen={mobileMenuOpen}
        onClose={() => setMobileMenuOpen(false)}
      />

      {/* Main Content Area */}
      <div className="flex-1 flex flex-col min-w-0">
        {/* Top Navbar */}
        <Header onMenuClick={() => setMobileMenuOpen(true)} />

        {/* Page View Container */}
        <main className="flex-1 p-4 sm:p-6 lg:p-8 max-w-7xl w-full mx-auto">
          <Outlet />
        </main>

        {/* Institutional Footer */}
        <footer className="py-4 px-6 text-center text-xs text-[#6B7280] border-t border-[#D9DEEA] bg-[#FFFFFF]">
          <p>© {new Date().getFullYear()} CubiBook — Sistema Universitario de Gestión de Cubículos</p>
        </footer>
      </div>

      {/* HU046 – Asistente inteligente CubiBook AI (montado una sola vez en el layout del estudiante) */}
      <CubiBookAI />
    </div>
  );
}
