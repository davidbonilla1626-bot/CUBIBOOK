import React, { useState, useEffect } from 'react';
import {
  getAllResourcesAdmin,
  createResourceAdmin,
  updateResourceAdmin
} from '../../services/adminService';
import {
  Sparkles,
  PlusCircle,
  Pencil,
  Loader2,
  RefreshCw,
  X,
  Tv,
  Presentation,
  Wind,
  Zap,
  Monitor,
  CheckCircle2,
  AlertTriangle
} from 'lucide-react';

const AVAILABLE_ICONS = [
  { name: 'Sparkles', icon: Sparkles, label: 'Especial / Varios' },
  { name: 'Tv', icon: Tv, label: 'Pantalla Smart TV' },
  { name: 'Presentation', icon: Presentation, label: 'Pizarra Acrílica' },
  { name: 'Wind', icon: Wind, label: 'Aire Acondicionado' },
  { name: 'Zap', icon: Zap, label: 'Tomas de Corriente' },
  { name: 'Monitor', icon: Monitor, label: 'Computadora / Monitor' },
];

function renderIcon(iconName) {
  const item = AVAILABLE_ICONS.find((i) => i.name.toLowerCase() === (iconName || '').toLowerCase());
  const IconComponent = item ? item.icon : Sparkles;
  return <IconComponent className="w-4 h-4 text-[#1C22CF]" />;
}

export default function AdminResourcesPage() {
  const [resources, setResources] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  // Modal Crear / Editar
  const [modalOpen, setModalOpen] = useState(false);
  const [editingResource, setEditingResource] = useState(null);
  const [formSubmitting, setFormSubmitting] = useState(false);
  const [formError, setFormError] = useState(null);

  const [formData, setFormData] = useState({
    nombre: '',
    icono: 'Sparkles',
    descripcion: '',
    activo: true,
  });

  const loadResources = async () => {
    setLoading(true);
    setError(null);
    const res = await getAllResourcesAdmin();
    if (res.success) {
      setResources(res.data);
    } else {
      setError(res.error || 'Error al cargar recursos.');
    }
    setLoading(false);
  };

  useEffect(() => {
    loadResources();
  }, []);

  const openCreateModal = () => {
    setEditingResource(null);
    setFormData({
      nombre: '',
      icono: 'Sparkles',
      descripcion: '',
      activo: true,
    });
    setFormError(null);
    setModalOpen(true);
  };

  const openEditModal = (res) => {
    setEditingResource(res);
    setFormData({
      nombre: res.nombre || '',
      icono: res.icono || 'Sparkles',
      descripcion: res.descripcion || '',
      activo: res.activo !== undefined ? res.activo : true,
    });
    setFormError(null);
    setModalOpen(true);
  };

  const handleFormSubmit = async (e) => {
    e.preventDefault();
    setFormError(null);

    if (!formData.nombre.trim()) {
      setFormError('El nombre del recurso es obligatorio.');
      return;
    }

    setFormSubmitting(true);

    try {
      let res;
      if (editingResource) {
        res = await updateResourceAdmin(editingResource.id, formData);
      } else {
        res = await createResourceAdmin(formData);
      }

      if (res.success) {
        setModalOpen(false);
        await loadResources();
      } else {
        setFormError(res.error || 'Error al guardar el recurso.');
      }
    } catch (err) {
      setFormError('Excepción al procesar el recurso.');
    } finally {
      setFormSubmitting(false);
    }
  };

  const toggleResourceActive = async (res) => {
    const resUpdate = await updateResourceAdmin(res.id, {
      ...res,
      activo: !res.activo,
    });
    if (resUpdate.success) {
      await loadResources();
    }
  };

  return (
    <div className="space-y-6 animate-fadeIn">
      {/* Banner */}
      <div className="bg-[#FFFFFF] rounded-2xl border border-[#E2E6F0] p-6 flex flex-col sm:flex-row sm:items-center justify-between gap-4 shadow-sm">
        <div>
          <h1 className="text-xl sm:text-2xl font-bold text-[#070B75] tracking-tight flex items-center gap-2.5">
            <Sparkles className="w-6 h-6 text-[#1C22CF]" />
            <span>Catálogo de Recursos y Equipamiento</span>
          </h1>
          <p className="text-[#6B7280] text-xs sm:text-sm mt-1">
            Administra los elementos tecnológicos y mobiliario que pueden asociarse a cada cubículo.
          </p>
        </div>

        <button
          onClick={openCreateModal}
          className="inline-flex items-center gap-2 px-4 py-2.5 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white text-xs font-semibold transition-colors shadow-sm self-start sm:self-auto"
        >
          <PlusCircle className="w-4 h-4" />
          <span>Nuevo Recurso</span>
        </button>
      </div>

      {loading && (
        <div className="text-center py-12 text-[#6B7280]">
          <Loader2 className="w-8 h-8 animate-spin mx-auto text-[#1C22CF] mb-2" />
          <p className="text-xs">Cargando catálogo de recursos...</p>
        </div>
      )}

      {!loading && error && (
        <div className="bg-[#DC2626]/10 border border-[#DC2626]/25 p-6 rounded-xl text-center text-[#DC2626] text-xs font-semibold">
          <p>{error}</p>
        </div>
      )}

      {/* Grid de Tarjetas de Recursos */}
      {!loading && !error && (
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4">
          {resources.map((res) => (
            <div
              key={res.id}
              className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-xl p-5 flex flex-col justify-between hover:border-[#D9DEEA] transition-colors shadow-sm"
            >
              <div>
                <div className="flex items-start justify-between gap-2 mb-3">
                  <div className="w-9 h-9 rounded-lg bg-[#1C22CF]/10 border border-[#1C22CF]/20 flex items-center justify-center">
                    {renderIcon(res.icono)}
                  </div>

                  <span
                    className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-semibold ${
                      res.activo
                        ? 'bg-[#16A34A]/10 text-[#16A34A] border border-[#16A34A]/25'
                        : 'bg-[#EEF1F8] text-[#6B7280] border border-[#D9DEEA]'
                    }`}
                  >
                    {res.activo ? 'Activo' : 'Inactivo'}
                  </span>
                </div>

                <h3 className="text-sm font-bold text-[#070B75]">{res.nombre}</h3>
                <p className="text-xs text-[#6B7280] mt-1 leading-relaxed">
                  {res.descripcion || 'Sin descripción adicional.'}
                </p>
              </div>

              <div className="pt-4 border-t border-[#E2E6F0] mt-4 flex items-center justify-between">
                <button
                  type="button"
                  onClick={() => toggleResourceActive(res)}
                  className="text-xs text-[#6B7280] hover:text-[#070B75] font-medium transition-colors"
                >
                  {res.activo ? 'Desactivar' : 'Activar'}
                </button>

                <button
                  type="button"
                  onClick={() => openEditModal(res)}
                  className="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg bg-[#1C22CF]/10 hover:bg-[#1C22CF]/20 text-[#1C22CF] text-xs font-semibold transition-colors"
                >
                  <Pencil className="w-3.5 h-3.5" />
                  <span>Editar</span>
                </button>
              </div>
            </div>
          ))}
        </div>
      )}

      {/* Modal Crear / Editar Recurso */}
      {modalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-[#070B75]/35 backdrop-blur-xs animate-fadeIn">
          <div className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-2xl max-w-md w-full max-h-[90vh] overflow-y-auto p-5 sm:p-6 space-y-4 shadow-2xl">
            <div className="flex items-center justify-between border-b border-[#E2E6F0] pb-3">
              <h3 className="text-base font-bold text-[#070B75] flex items-center gap-2">
                <Sparkles className="w-5 h-5 text-[#1C22CF]" />
                <span>{editingResource ? 'Editar Recurso' : 'Nuevo Recurso'}</span>
              </h3>
              <button
                type="button"
                onClick={() => setModalOpen(false)}
                className="text-[#6B7280] hover:text-[#070B75] p-1"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {formError && (
              <div className="p-3 bg-[#DC2626]/10 border border-[#DC2626]/25 rounded-lg text-[#DC2626] text-xs font-medium">
                {formError}
              </div>
            )}

            <form onSubmit={handleFormSubmit} className="space-y-4 text-xs">
              <div>
                <label className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1">
                  Nombre del Recurso *
                </label>
                <input
                  type="text"
                  required
                  placeholder="Ej: Pantalla Smart TV 65"
                  value={formData.nombre}
                  onChange={(e) => setFormData({ ...formData, nombre: e.target.value })}
                  className="w-full bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg px-3 py-2 text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>

              <div>
                <label className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1">
                  Icono Representativo
                </label>
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                  {AVAILABLE_ICONS.map((item) => {
                    const isSelected = formData.icono === item.name;
                    const Icon = item.icon;
                    return (
                      <button
                        key={item.name}
                        type="button"
                        onClick={() => setFormData({ ...formData, icono: item.name })}
                        className={`p-2 rounded-lg border text-left flex items-center gap-2 transition-colors ${
                          isSelected
                            ? 'bg-[#1C22CF]/10 border-[#1C22CF] text-[#1C22CF] font-semibold'
                            : 'bg-[#FFFFFF] border-[#D9DEEA] text-[#1F2937] hover:bg-[#F7F8FC]'
                        }`}
                      >
                        <Icon className="w-4 h-4 text-[#1C22CF] flex-shrink-0" />
                        <span className="truncate text-[11px]">{item.label}</span>
                      </button>
                    );
                  })}
                </div>
              </div>

              <div>
                <label className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1">
                  Descripción
                </label>
                <textarea
                  rows="3"
                  placeholder="Especificaciones o modelo del equipamiento..."
                  value={formData.descripcion}
                  onChange={(e) => setFormData({ ...formData, descripcion: e.target.value })}
                  className="w-full bg-[#FFFFFF] border border-[#D9DEEA] rounded-lg px-3 py-2 text-[#1F2937] focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/30 focus:border-[#1C22CF]"
                />
              </div>

              <div>
                <span className="block text-[11px] font-semibold text-[#070B75] uppercase tracking-wider mb-1.5">
                  Estado de disponibilidad
                </span>
                <div
                  role="radiogroup"
                  aria-label="Estado de disponibilidad del recurso"
                  data-testid="resource-active-radiogroup"
                  className="grid grid-cols-2 gap-2 p-1 rounded-xl bg-[#EEF1F8] border border-[#D9DEEA]"
                >
                  <button
                    type="button"
                    role="radio"
                    aria-checked={Boolean(formData.activo)}
                    onClick={() => setFormData({ ...formData, activo: true })}
                    className={`py-1.5 px-3 rounded-lg text-xs font-semibold transition-colors ${
                      formData.activo
                        ? 'bg-[#1C22CF] text-[#FFFFFF] shadow-xs'
                        : 'text-[#070B75] hover:bg-[#FFFFFF]/70'
                    }`}
                  >
                    Habilitado (Activo)
                  </button>
                  <button
                    type="button"
                    role="radio"
                    aria-checked={!formData.activo}
                    onClick={() => setFormData({ ...formData, activo: false })}
                    className={`py-1.5 px-3 rounded-lg text-xs font-semibold transition-colors ${
                      !formData.activo
                        ? 'bg-[#6B7280] text-[#FFFFFF] shadow-xs'
                        : 'text-[#070B75] hover:bg-[#FFFFFF]/70'
                    }`}
                  >
                    Inactivo
                  </button>
                </div>
              </div>

              <div className="pt-4 border-t border-[#E2E6F0] flex items-center justify-end gap-3">
                <button
                  type="button"
                  onClick={() => setModalOpen(false)}
                  className="px-4 py-2 rounded-lg bg-[#FFFFFF] hover:bg-[#EEF1F8] text-[#070B75] border border-[#D9DEEA] font-semibold"
                >
                  Cancelar
                </button>
                <button
                  type="submit"
                  disabled={formSubmitting}
                  className="px-5 py-2 rounded-lg bg-[#1C22CF] hover:bg-[#161BB0] text-white font-semibold inline-flex items-center gap-2 disabled:opacity-50"
                >
                  {formSubmitting && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                  <span>{editingResource ? 'Guardar Cambios' : 'Crear Recurso'}</span>
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
