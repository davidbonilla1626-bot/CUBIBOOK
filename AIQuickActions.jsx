import React from 'react';
import { Bot, HelpCircle } from 'lucide-react';
import { AI_WELCOME_MESSAGE, AI_QUICK_ACTIONS } from '../../services/aiService';

/**
 * HU046 – Fase 2: Pantalla de bienvenida y consultas rápidas de CubiBook AI
 * - Muestra el mensaje institucional de bienvenida.
 * - Las consultas rápidas envían mensajes reales mediante aiService (sin respuestas simuladas).
 */
export default function AIQuickActions({
  onSelectQuickAction,
  disabled = false,
  showQuickButtons = true,
}) {
  return (
    <div
      data-testid="ai-welcome-panel"
      className="space-y-3"
    >
      {/* Mensaje institucional de bienvenida */}
      <div className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-xl p-4 shadow-2xs">
        <div className="flex items-start gap-3">
          <div className="w-8 h-8 rounded-lg bg-[#070B75] text-[#FFFFFF] flex items-center justify-center flex-shrink-0 mt-0.5">
            <Bot className="w-4 h-4 text-[#DDE2FF]" />
          </div>
          <div className="space-y-1.5 min-w-0">
            <div className="flex items-center gap-2">
              <span className="text-xs font-bold text-[#070B75]">CubiBook AI</span>
              <span className="text-[10px] font-semibold px-2 py-0.5 rounded-full bg-[#EEF1F8] text-[#1C22CF] border border-[#D9DEEA]">
                Orientación
              </span>
            </div>
            <p
              data-testid="ai-welcome-text"
              className="text-xs text-[#1F2937] leading-relaxed"
            >
              {AI_WELCOME_MESSAGE}
            </p>
          </div>
        </div>
      </div>

      {/* Consultas rápidas */}
      {showQuickButtons && (
        <div
          data-testid="ai-quick-actions"
          className="space-y-2"
        >
          <p className="text-[11px] font-semibold text-[#6B7280] uppercase tracking-wider px-1 flex items-center gap-1.5">
            <HelpCircle className="w-3.5 h-3.5 text-[#1C22CF]" />
            <span>Consultas rápidas</span>
          </p>
          <div className="grid grid-cols-1 gap-1.5">
            {AI_QUICK_ACTIONS.map((question, index) => (
              <button
                key={question}
                type="button"
                data-testid={`ai-quick-action-${index}`}
                disabled={disabled}
                onClick={() => onSelectQuickAction(question)}
                className="text-left text-xs font-medium text-[#070B75] bg-[#FFFFFF] hover:bg-[#EEF1F8] hover:border-[#1C22CF]/40 border border-[#D9DEEA] rounded-lg px-3 py-2 transition-colors focus:outline-none focus:ring-2 focus:ring-[#1C22CF]/25 disabled:opacity-50 disabled:cursor-not-allowed cursor-pointer"
              >
                {question}
              </button>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
