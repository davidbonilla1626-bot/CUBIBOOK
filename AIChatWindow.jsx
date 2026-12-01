import React, { useEffect, useRef } from 'react';
import {
  Bot,
  Minus,
  X,
  RotateCcw,
  Send,
  AlertCircle,
  RefreshCw,
  ShieldCheck,
} from 'lucide-react';
import { AI_MAX_MESSAGE_LENGTH } from '../../services/aiService';
import AIQuickActions from './AIQuickActions';
import AIMessage from './AIMessage';
import AITypingIndicator from './AITypingIndicator';

/**
 * HU046 – Fase 2: Ventana flotante del asistente inteligente CubiBook AI
 */
export default function AIChatWindow({
  messages = [],
  inputText = '',
  onInputChange,
  onSendMessage,
  onQuickAction,
  onContinueBooking,
  isSending = false,
  errorState = null,
  onRetry,
  onMinimize,
  onClose,
  showResetConfirm = false,
  onRequestNewConversation,
  onConfirmNewConversation,
  onCancelNewConversation,
}) {
  const messagesEndRef = useRef(null);
  const textareaRef = useRef(null);

  // Desplazamiento automático al último mensaje o indicador de escritura
  useEffect(() => {
    if (
      messagesEndRef.current &&
      typeof messagesEndRef.current.scrollIntoView === 'function'
    ) {
      messagesEndRef.current.scrollIntoView({ behavior: 'smooth', block: 'end' });
    }
  }, [messages.length, isSending, errorState]);

  const trimmedLength = inputText.trim().length;
  const charCount = inputText.length;
  const isOverLimit = charCount > AI_MAX_MESSAGE_LENGTH;
  const canSend = !isSending && trimmedLength > 0 && !isOverLimit;

  const handleKeyDown = (e) => {
    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      if (canSend) {
        onSendMessage();
      }
    }
  };

  const handleFormSubmit = (e) => {
    e.preventDefault();
    if (canSend) {
      onSendMessage();
    }
  };

  return (
    <section
      role="dialog"
      aria-label="Asistente inteligente CubiBook AI"
      data-testid="ai-chat-window"
      className="fixed bottom-3 right-3 left-3 sm:left-auto sm:bottom-5 sm:right-5 z-30 w-auto sm:w-[400px] max-w-full h-[calc(100vh-5.5rem)] max-h-[600px] min-h-[380px] bg-[#FFFFFF] border border-[#D9DEEA] rounded-2xl shadow-xl flex flex-col overflow-hidden animate-fadeIn"
    >
      {/* Encabezado institucional (#070B75) */}
      <header className="bg-[#070B75] text-[#FFFFFF] px-4 py-3 flex items-center justify-between gap-2 border-b border-white/10 flex-shrink-0">
        <div className="flex items-center gap-2.5 min-w-0">
          <div className="w-8 h-8 rounded-lg bg-[#1C22CF] text-[#FFFFFF] flex items-center justify-center ring-1 ring-white/20 flex-shrink-0">
            <Bot className="w-4 h-4 text-[#FFFFFF]" />
          </div>
          <div className="min-w-0">
            <h2 className="text-sm font-bold text-[#FFFFFF] tracking-tight truncate">
              CubiBook AI
            </h2>
            <p className="text-[11px] text-[#DDE2FF] truncate">
              Asistente inteligente universitario
            </p>
          </div>
        </div>

        {/* Acciones del encabezado: Nueva conversación, Minimizar, Cerrar */}
        <div className="flex items-center gap-1 flex-shrink-0">
          <button
            type="button"
            data-testid="ai-new-conversation-button"
            onClick={onRequestNewConversation}
            title="Nueva conversación"
            aria-label="Nueva conversación"
            className="p-1.5 rounded-lg text-[#DDE2FF] hover:text-[#FFFFFF] hover:bg-white/10 transition-colors focus:outline-none focus:ring-2 focus:ring-white/30 cursor-pointer"
          >
            <RotateCcw className="w-4 h-4" />
          </button>

          <button
            type="button"
            data-testid="ai-minimize-button"
            onClick={onMinimize}
            title="Minimizar"
            aria-label="Minimizar"
            className="p-1.5 rounded-lg text-[#DDE2FF] hover:text-[#FFFFFF] hover:bg-white/10 transition-colors focus:outline-none focus:ring-2 focus:ring-white/30 cursor-pointer"
          >
            <Minus className="w-4 h-4" />
          </button>

          <button
            type="button"
            data-testid="ai-close-button"
            onClick={onClose}
            title="Cerrar"
            aria-label="Cerrar"
            className="p-1.5 rounded-lg text-[#DDE2FF] hover:text-[#FFFFFF] hover:bg-white/10 transition-colors focus:outline-none focus:ring-2 focus:ring-white/30 cursor-pointer"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      </header>

      {/* Confirmación para iniciar nueva conversación cuando ya existen mensajes */}
      {showResetConfirm && (
        <div
          data-testid="ai-confirm-reset-bar"
          className="bg-[#EEF1F8] border-b border-[#D9DEEA] px-4 py-2.5 flex items-center justify-between gap-2 text-xs flex-shrink-0"
        >
          <span className="text-[#070B75] font-medium">
            ¿Iniciar nueva conversación y borrar el historial actual?
          </span>
          <div className="flex items-center gap-1.5 flex-shrink-0">
            <button
              type="button"
              data-testid="ai-confirm-reset-yes"
              onClick={onConfirmNewConversation}
              className="px-2.5 py-1 rounded-md bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] font-semibold transition-colors cursor-pointer"
            >
              Confirmar
            </button>
            <button
              type="button"
              data-testid="ai-confirm-reset-no"
              onClick={onCancelNewConversation}
              className="px-2.5 py-1 rounded-md bg-[#FFFFFF] hover:bg-[#F7F8FC] text-[#070B75] border border-[#D9DEEA] font-semibold transition-colors cursor-pointer"
            >
              Cancelar
            </button>
          </div>
        </div>
      )}

      {/* Contenedor desplazable de mensajes */}
      <div
        data-testid="ai-messages-container"
        className="flex-1 overflow-y-auto p-3.5 sm:p-4 space-y-3.5 bg-[#F7F8FC]"
      >
        <AIQuickActions
          onSelectQuickAction={onQuickAction}
          disabled={isSending}
          showQuickButtons={messages.length === 0}
        />

        {messages.map((msg) => (
          <AIMessage
            key={msg.id}
            message={msg}
            onContinueBooking={onContinueBooking}
          />
        ))}

        {isSending && <AITypingIndicator />}

        {errorState && (
          <div
            data-testid="ai-error-banner"
            role="alert"
            className="bg-[#FFFFFF] border border-[#DC2626]/30 rounded-xl p-3.5 shadow-2xs space-y-2.5 animate-fadeIn"
          >
            <div className="flex items-start gap-2.5 text-xs text-[#DC2626]">
              <AlertCircle className="w-4 h-4 flex-shrink-0 mt-0.5" />
              <p className="font-medium leading-relaxed">{errorState.message}</p>
            </div>

            {errorState.canRetry && onRetry && (
              <div className="flex justify-end">
                <button
                  type="button"
                  data-testid="ai-retry-button"
                  disabled={isSending}
                  onClick={onRetry}
                  className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-[#EEF1F8] hover:bg-[#DDE2FF] text-[#070B75] border border-[#D9DEEA] text-xs font-semibold transition-colors disabled:opacity-50 cursor-pointer"
                >
                  <RefreshCw className="w-3.5 h-3.5 text-[#1C22CF]" />
                  <span>Reintentar</span>
                </button>
              </div>
            )}
          </div>
        )}

        <div ref={messagesEndRef} />
      </div>

      {/* Área de escritura y advertencia de privacidad */}
      <form
        onSubmit={handleFormSubmit}
        className="bg-[#FFFFFF] border-t border-[#D9DEEA] p-3 space-y-2 flex-shrink-0"
      >
        <div className="flex items-center justify-between gap-2 text-[10px] text-[#6B7280] px-0.5">
          <span className="inline-flex items-center gap-1 truncate">
            <ShieldCheck className="w-3 h-3 text-[#1C22CF] flex-shrink-0" />
            <span className="truncate">
              No ingreses contraseñas ni datos personales sensibles.
            </span>
          </span>
          <span
            data-testid="ai-char-counter"
            className={`font-semibold flex-shrink-0 ${
              isOverLimit
                ? 'text-[#DC2626]'
                : charCount >= AI_MAX_MESSAGE_LENGTH - 50
                ? 'text-[#D97706]'
                : 'text-[#6B7280]'
            }`}
          >
            {charCount}/{AI_MAX_MESSAGE_LENGTH}
          </span>
        </div>

        <div className="flex items-end gap-2">
          <textarea
            ref={textareaRef}
            id="cubibook-ai-input"
            name="aiMessage"
            data-testid="ai-chat-input"
            rows={2}
            value={inputText}
            onChange={(e) => onInputChange(e.target.value)}
            onKeyDown={handleKeyDown}
            placeholder="Escribe tu consulta sobre CubiBook..."
            aria-label="Escribe tu consulta sobre CubiBook"
            className={`flex-1 resize-none rounded-xl px-3 py-2 text-xs text-[#1F2937] placeholder-[#6B7280] bg-[#F7F8FC] border transition-colors focus:outline-none focus:bg-[#FFFFFF] focus:ring-2 ${
              isOverLimit
                ? 'border-[#DC2626] focus:border-[#DC2626] focus:ring-[#DC2626]/20'
                : 'border-[#D9DEEA] focus:border-[#1C22CF] focus:ring-[#1C22CF]/20'
            }`}
          />

          <button
            type="submit"
            data-testid="ai-send-button"
            disabled={!canSend}
            title="Enviar mensaje"
            aria-label="Enviar mensaje"
            className="h-9 px-3.5 rounded-xl bg-[#1C22CF] hover:bg-[#161BB0] text-[#FFFFFF] text-xs font-semibold inline-flex items-center justify-center gap-1.5 shadow-2xs transition-colors disabled:opacity-50 disabled:cursor-not-allowed flex-shrink-0 cursor-pointer"
          >
            <Send className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Enviar</span>
          </button>
        </div>

        {isOverLimit && (
          <p
            data-testid="ai-length-warning"
            className="text-[11px] text-[#DC2626] font-medium px-0.5"
          >
            El mensaje supera el límite permitido de {AI_MAX_MESSAGE_LENGTH} caracteres.
          </p>
        )}
      </form>
    </section>
  );
}
