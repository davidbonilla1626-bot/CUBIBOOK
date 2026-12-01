import React from 'react';
import { Bot, Sparkles } from 'lucide-react';

/**
 * HU046 – Fase 2: Botón flotante del asistente CubiBook AI
 * - Ubicado en la esquina inferior derecha del panel del estudiante.
 * - Accesible por teclado, con tooltip "Abrir asistente inteligente".
 * - z-30 para no cubrir modales existentes del sistema (z-40 / z-50).
 */
export default function AIChatButton({
  onClick,
  isMinimized = false,
  hasActiveConversation = false,
}) {
  return (
    <div className="fixed bottom-4 right-4 sm:bottom-6 sm:right-6 z-30 animate-fadeIn">
      <button
        type="button"
        data-testid="ai-chat-floating-button"
        onClick={onClick}
        title="Abrir asistente inteligente"
        aria-label="Abrir asistente inteligente"
        className="group relative inline-flex items-center gap-2.5 px-4 py-3 rounded-full bg-[#070B75] hover:bg-[#1C22CF] text-[#FFFFFF] shadow-lg border border-[#1C22CF]/40 transition-all duration-200 focus:outline-none focus:ring-2 focus:ring-[#1C22CF] focus:ring-offset-2 cursor-pointer"
      >
        <span className="relative flex items-center justify-center w-8 h-8 rounded-full bg-[#1C22CF] group-hover:bg-[#070B75] text-[#FFFFFF] transition-colors">
          <Bot className="w-4 h-4 text-[#FFFFFF]" />
          <Sparkles className="w-2.5 h-2.5 text-[#DDE2FF] absolute -top-0.5 -right-0.5" />
        </span>

        <span className="text-xs sm:text-sm font-bold tracking-tight pr-0.5">
          CubiBook AI
        </span>

        {isMinimized && hasActiveConversation && (
          <span
            data-testid="ai-minimized-active-badge"
            className="w-2.5 h-2.5 rounded-full bg-emerald-400 ring-2 ring-[#070B75]"
            title="Conversación activa minimizada"
          />
        )}
      </button>
    </div>
  );
}
