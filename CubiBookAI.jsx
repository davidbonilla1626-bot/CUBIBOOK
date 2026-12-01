import React, { useState, useEffect, useRef, useCallback } from 'react';
import { useInRouterContext, useNavigate } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
import {
  sendCubiBookAiMessage,
  createInitialAvailabilityContext,
  buildAssistedBookingUrl,
  AI_MAX_MESSAGE_LENGTH,
  AI_MAX_HISTORY_MESSAGES,
  AI_UNAVAILABLE_MESSAGE,
} from '../../services/aiService';
import AIChatButton from './AIChatButton';
import AIChatWindow from './AIChatWindow';

function formatMessageTime(dateObj = new Date()) {
  try {
    return new Intl.DateTimeFormat('es-SV', {
      hour: '2-digit',
      minute: '2-digit',
    }).format(dateObj);
  } catch {
    return '';
  }
}

/**
 * HU046 – Fase 2: Controlador principal del asistente inteligente CubiBook AI
 * - Se monta una sola vez dentro de `MainLayout` (exclusivo para estudiantes autenticados).
 * - Conserva la conversación en memoria durante la navegación entre vistas de estudiante.
 * - Limpia todo el historial, estados y descarta respuestas pendientes al cerrar sesión o cambiar de usuario.
 */
// El estado de router es constante durante la vida del componente, por lo que el hook condicional es estable
function useSafeNavigate() {
  const inRouter = useInRouterContext();
  // eslint-disable-next-line react-hooks/rules-of-hooks
  return inRouter ? useNavigate() : null;
}

export default function CubiBookAI() {
  const { user, role, isAuthenticated, loading } = useAuth();
  const navigate = useSafeNavigate();

  const [isOpen, setIsOpen] = useState(false);
  const [isMinimized, setIsMinimized] = useState(false);
  const [messages, setMessages] = useState([]);
  const [inputText, setInputText] = useState('');
  const [isSending, setIsSending] = useState(false);
  const [errorState, setErrorState] = useState(null);
  const [showResetConfirm, setShowResetConfirm] = useState(false);
  const [availabilityContext, setAvailabilityContext] = useState(() =>
    createInitialAvailabilityContext()
  );

  const activeUserIdRef = useRef(null);
  const inFlightRef = useRef(false);
  const requestGenerationRef = useRef(0);
  const messageCounterRef = useRef(0);

  const normRole = String(role || '').toLowerCase().trim();
  const isStudentAuthenticated =
    !loading &&
    Boolean(isAuthenticated) &&
    Boolean(user?.id) &&
    (normRole === 'student' || normRole === 'estudiante');

  // Limpieza automática e invalidación de solicitudes al cerrar sesión o cambiar de estudiante
  useEffect(() => {
    const currentUserId = isStudentAuthenticated ? user.id : null;
    if (activeUserIdRef.current !== currentUserId) {
      activeUserIdRef.current = currentUserId;
      requestGenerationRef.current += 1;
      inFlightRef.current = false;
      setMessages([]);
      setInputText('');
      setIsSending(false);
      setErrorState(null);
      setShowResetConfirm(false);
      setAvailabilityContext(createInitialAvailabilityContext());
      setIsOpen(false);
      setIsMinimized(false);
    }
  }, [isStudentAuthenticated, user?.id]);

  // Invalidar solicitudes al desmontar
  useEffect(() => {
    return () => {
      requestGenerationRef.current += 1;
      inFlightRef.current = false;
    };
  }, []);

  const dispatchMessageToAi = useCallback(
    async (rawText, { appendUserMessage = true, priorMessagesSnapshot = null } = {}) => {
      if (!isStudentAuthenticated || inFlightRef.current) return;

      const cleanText = typeof rawText === 'string' ? rawText.trim() : '';
      if (!cleanText || cleanText.length > AI_MAX_MESSAGE_LENGTH) return;

      const baseMessages = Array.isArray(priorMessagesSnapshot)
        ? priorMessagesSnapshot
        : messages;

      // Construir contexto conversacional limitado (máximo 6 mensajes previos)
      const historyForContext = baseMessages
        .filter((m) => m && (m.role === 'user' || m.role === 'assistant') && m.content)
        .slice(-AI_MAX_HISTORY_MESSAGES)
        .map((m) => ({
          role: m.role,
          content: m.content,
        }));

      let updatedMessages = baseMessages;
      if (appendUserMessage) {
        messageCounterRef.current += 1;
        const userMessage = {
          id: `ai-msg-user-${messageCounterRef.current}`,
          role: 'user',
          content: cleanText,
          timeLabel: formatMessageTime(new Date()),
        };
        updatedMessages = [...baseMessages, userMessage];
        setMessages(updatedMessages);
        setInputText('');
      }

      setErrorState(null);
      setShowResetConfirm(false);
      setIsSending(true);
      inFlightRef.current = true;

      requestGenerationRef.current += 1;
      const currentGen = requestGenerationRef.current;
      const requestUserId = user.id;

      try {
        const callOptions = {
          userRole: normRole,
          history: historyForContext,
          enableAvailabilityEngine: true,
        };
        if (availabilityContext?.hasActiveAvailabilityFlow) {
          callOptions.availabilityContext = availabilityContext;
        }

        const response = await sendCubiBookAiMessage(cleanText, callOptions);

        // Protección contra respuestas obsoletas (cambio de conversación, nueva conversación o logout)
        if (
          requestGenerationRef.current !== currentGen ||
          activeUserIdRef.current !== requestUserId
        ) {
          return;
        }

        if (response.context && typeof response.context === 'object') {
          setAvailabilityContext(response.context);
        }

        if (!response.success || !response.reply) {
          setErrorState({
            code: response.code || 'ai_unavailable',
            message: response.error || AI_UNAVAILABLE_MESSAGE,
            failedPrompt: cleanText,
            historySnapshot: baseMessages,
            canRetry: response.code !== 'unauthenticated' && response.code !== 'forbidden_role',
          });
          return;
        }

        messageCounterRef.current += 1;
        const assistantMessage = {
          id: `ai-msg-assistant-${messageCounterRef.current}`,
          role: 'assistant',
          content: response.reply,
          cubicles: Array.isArray(response.cubicles) ? response.cubicles : [],
          disclaimer: response.disclaimer || null,
          model: response.model,
          timeLabel: formatMessageTime(new Date()),
        };

        setMessages((prev) => [...prev, assistantMessage]);
      } catch {
        if (
          requestGenerationRef.current !== currentGen ||
          activeUserIdRef.current !== requestUserId
        ) {
          return;
        }
        setErrorState({
          code: 'ai_unavailable',
          message: AI_UNAVAILABLE_MESSAGE,
          failedPrompt: cleanText,
          historySnapshot: baseMessages,
          canRetry: true,
        });
      } finally {
        if (
          requestGenerationRef.current === currentGen &&
          activeUserIdRef.current === requestUserId
        ) {
          inFlightRef.current = false;
          setIsSending(false);
        }
      }
    },
    [availabilityContext, isStudentAuthenticated, messages, normRole, user?.id]
  );

  const handleOpenChat = () => {
    setIsOpen(true);
    setIsMinimized(false);
  };

  const handleMinimizeChat = () => {
    setIsOpen(false);
    setIsMinimized(true);
    setShowResetConfirm(false);
  };

  // Reserva asistida: navega al formulario oficial (/reservar/:cubiculoId) y minimiza el chat.
  // Los parámetros son solo sugerencias; BookingPage y el backend los validan de forma independiente.
  const handleContinueBooking = (cubicle, bookingUrl) => {
    const target = buildAssistedBookingUrl({
      cubicleId: cubicle?.id,
      dateISO: cubicle?.dateISO,
      startTime: cubicle?.startTime,
      endTime: cubicle?.endTime,
      studentCount: cubicle?.studentCount,
    });
    const safeTarget = String(target).startsWith('/reservar/') ? target : bookingUrl;
    if (!String(safeTarget || '').startsWith('/reservar/')) return;
    setAvailabilityContext((prev) => ({ ...prev, selectedCubicleId: cubicle.id }));
    setIsOpen(false);
    setIsMinimized(true);
    setShowResetConfirm(false);
    if (navigate) navigate(safeTarget);
  };

  const handleCloseChat = () => {
    setIsOpen(false);
    setIsMinimized(false);
    setShowResetConfirm(false);
  };

  const handleRequestNewConversation = () => {
    if (messages.length > 0 || errorState) {
      setShowResetConfirm(true);
      return;
    }
    handleConfirmNewConversation();
  };

  const handleConfirmNewConversation = () => {
    requestGenerationRef.current += 1;
    inFlightRef.current = false;
    setIsSending(false);
    setMessages([]);
    setInputText('');
    setErrorState(null);
    setShowResetConfirm(false);
    setAvailabilityContext(createInitialAvailabilityContext());
  };

  const handleCancelNewConversation = () => {
    setShowResetConfirm(false);
  };

  const handleRetry = () => {
    if (!errorState?.failedPrompt || isSending) return;
    dispatchMessageToAi(errorState.failedPrompt, {
      appendUserMessage: false,
      priorMessagesSnapshot: errorState.historySnapshot || messages.slice(0, -1),
    });
  };

  if (!isStudentAuthenticated) {
    return null;
  }

  return (
    <>
      {!isOpen && (
        <AIChatButton
          onClick={handleOpenChat}
          isMinimized={isMinimized}
          hasActiveConversation={messages.length > 0}
        />
      )}

      {isOpen && (
        <AIChatWindow
          messages={messages}
          inputText={inputText}
          onInputChange={setInputText}
          onSendMessage={() => dispatchMessageToAi(inputText, { appendUserMessage: true })}
          onQuickAction={(promptText) =>
            dispatchMessageToAi(promptText, { appendUserMessage: true })
          }
          isSending={isSending}
          errorState={errorState}
          onRetry={handleRetry}
          onMinimize={handleMinimizeChat}
          onClose={handleCloseChat}
          onContinueBooking={handleContinueBooking}
          showResetConfirm={showResetConfirm}
          onRequestNewConversation={handleRequestNewConversation}
          onConfirmNewConversation={handleConfirmNewConversation}
          onCancelNewConversation={handleCancelNewConversation}
        />
      )}
    </>
  );
}
