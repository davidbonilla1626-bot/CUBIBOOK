import React from 'react';
import { Bot } from 'lucide-react';

/**
 * HU046 – Fase 2: Indicador de escritura mientras CubiBook AI procesa una respuesta en Gemini.
 */
export default function AITypingIndicator() {
  return (
    <div
      data-testid="ai-typing-indicator"
      role="status"
      aria-live="polite"
      className="flex items-start gap-2.5 animate-fadeIn"
    >
      <div className="w-7 h-7 rounded-lg bg-[#070B75] text-[#FFFFFF] flex items-center justify-center flex-shrink-0 mt-0.5">
        <Bot className="w-3.5 h-3.5 text-[#DDE2FF]" />
      </div>

      <div className="bg-[#FFFFFF] border border-[#E2E6F0] rounded-xl rounded-tl-xs px-3.5 py-2.5 shadow-2xs inline-flex items-center gap-2">
        <span className="flex items-center gap-1" aria-hidden="true">
          <span className="w-1.5 h-1.5 rounded-full bg-[#1C22CF] animate-bounce" />
          <span
            className="w-1.5 h-1.5 rounded-full bg-[#1C22CF] animate-bounce"
            style={{ animationDelay: '150ms' }}
          />
          <span
            className="w-1.5 h-1.5 rounded-full bg-[#1C22CF] animate-bounce"
            style={{ animationDelay: '300ms' }}
          />
        </span>
        <span className="text-[11px] font-medium text-[#6B7280]">
          CubiBook AI está escribiendo...
        </span>
      </div>
    </div>
  );
}
