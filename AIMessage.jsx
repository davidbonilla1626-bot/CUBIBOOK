import React from 'react';
import { Bot, User, Info } from 'lucide-react';
import AICubicleCard from './AICubicleCard';

/**
 * Renderizador seguro de Markdown ligero a elementos React puros (HU046 - Sección 10).
 * - Soporta: negritas (**texto**), código en línea (`código`), listas con viñetas (- / *),
 *   listas numeradas (1. ), párrafos y saltos de línea.
 * - NUNCA usa dangerouslySetInnerHTML ni interpreta HTML arbitrario (prevención total de XSS).
 */
export function renderSafeInlineMarkdown(lineText, keyPrefix = 'inline') {
  const source = String(lineText ?? '');
  if (!source) return null;

  // Tokenizar `código en línea` y **negritas** sin interpretar etiquetas HTML
  const tokenRegex = /(`[^`\n]+`|\*\*[^*\n]+\*\*)/g;
  const parts = source.split(tokenRegex);

  return parts.map((segment, index) => {
    if (!segment) return null;
    const tokenKey = `${keyPrefix}-${index}`;

    if (segment.startsWith('`') && segment.endsWith('`') && segment.length >= 3) {
      return (
        <code
          key={tokenKey}
          className="px-1.5 py-0.5 mx-0.5 rounded bg-[#EEF1F8] text-[#070B75] font-mono text-[11px] border border-[#D9DEEA]"
        >
          {segment.slice(1, -1)}
        </code>
      );
    }

    if (segment.startsWith('**') && segment.endsWith('**') && segment.length >= 5) {
      return (
        <strong key={tokenKey} className="font-bold">
          {segment.slice(2, -2)}
        </strong>
      );
    }

    return <React.Fragment key={tokenKey}>{segment}</React.Fragment>;
  });
}

export function renderSafeMarkdownBlocks(content = '') {
  const cleanText = String(content ?? '').replace(/\r\n/g, '\n');
  if (!cleanText.trim()) return null;

  const lines = cleanText.split('\n');
  const blocks = [];
  let currentList = null;
  let currentParagraphLines = [];

  const flushParagraph = () => {
    if (currentParagraphLines.length === 0) return;
    const pIndex = blocks.length;
    const linesCopy = [...currentParagraphLines];
    currentParagraphLines = [];
    blocks.push(
      <p key={`p-${pIndex}`} className="leading-relaxed">
        {linesCopy.map((l, idx) => (
          <React.Fragment key={`pl-${pIndex}-${idx}`}>
            {idx > 0 && <br />}
            {renderSafeInlineMarkdown(l, `p-${pIndex}-${idx}`)}
          </React.Fragment>
        ))}
      </p>
    );
  };

  const flushList = () => {
    if (!currentList) return;
    const lIndex = blocks.length;
    const { ordered, items } = currentList;
    currentList = null;
    const ListTag = ordered ? 'ol' : 'ul';
    blocks.push(
      <ListTag
        key={`list-${lIndex}`}
        className={`${
          ordered ? 'list-decimal' : 'list-disc'
        } pl-4 space-y-1 leading-relaxed`}
      >
        {items.map((itemText, idx) => (
          <li key={`li-${lIndex}-${idx}`}>
            {renderSafeInlineMarkdown(itemText, `li-${lIndex}-${idx}`)}
          </li>
        ))}
      </ListTag>
    );
  };

  lines.forEach((rawLine) => {
    const trimmed = rawLine.trim();

    if (!trimmed) {
      flushParagraph();
      flushList();
      return;
    }

    const unorderedMatch = trimmed.match(/^[-*•]\s+(.+)$/);
    if (unorderedMatch) {
      flushParagraph();
      if (!currentList || currentList.ordered) {
        flushList();
        currentList = { ordered: false, items: [] };
      }
      currentList.items.push(unorderedMatch[1]);
      return;
    }

    const orderedMatch = trimmed.match(/^\d+\.\s+(.+)$/);
    if (orderedMatch) {
      flushParagraph();
      if (!currentList || !currentList.ordered) {
        flushList();
        currentList = { ordered: true, items: [] };
      }
      currentList.items.push(orderedMatch[1]);
      return;
    }

    flushList();
    currentParagraphLines.push(rawLine);
  });

  flushParagraph();
  flushList();

  return blocks;
}

export default function AIMessage({ message, onContinueBooking }) {
  if (!message) return null;

  const isUser = message.role === 'user';
  const senderLabel = isUser ? 'Estudiante' : 'CubiBook AI';

  return (
    <div
      data-testid={`ai-message-${message.role}`}
      className={`flex items-start gap-2.5 ${
        isUser ? 'flex-row-reverse' : 'flex-row'
      } animate-fadeIn`}
    >
      {/* Icono del emisor */}
      <div
        className={`w-7 h-7 rounded-lg flex items-center justify-center flex-shrink-0 mt-0.5 ${
          isUser
            ? 'bg-[#1C22CF] text-[#FFFFFF]'
            : 'bg-[#070B75] text-[#FFFFFF]'
        }`}
      >
        {isUser ? (
          <User className="w-3.5 h-3.5 text-[#FFFFFF]" />
        ) : (
          <Bot className="w-3.5 h-3.5 text-[#DDE2FF]" />
        )}
      </div>

      {/* Burbuja de mensaje */}
      <div
        className={`max-w-[84%] rounded-xl px-3.5 py-2.5 text-xs shadow-2xs break-words ${
          isUser
            ? 'bg-[#1C22CF] text-[#FFFFFF] rounded-tr-xs'
            : 'bg-[#FFFFFF] text-[#1F2937] border border-[#E2E6F0] rounded-tl-xs'
        }`}
      >
        <div
          className={`flex items-center justify-between gap-3 mb-1 text-[10px] ${
            isUser ? 'text-[#DDE2FF]' : 'text-[#6B7280]'
          }`}
        >
          <span className="font-bold">{senderLabel}</span>
          {message.timeLabel && (
            <span data-testid="ai-message-time">{message.timeLabel}</span>
          )}
        </div>

        <div className="space-y-2">
          {isUser ? (
            <p className="whitespace-pre-wrap leading-relaxed">{message.content}</p>
          ) : (
            <>
              {renderSafeMarkdownBlocks(message.content)}

              {Array.isArray(message.cubicles) && message.cubicles.length > 0 && (
                <div
                  data-testid="ai-cubicles-results-list"
                  className="space-y-2 pt-1.5"
                >
                  {message.cubicles.map((cubicleItem) => (
                    <AICubicleCard
                      key={cubicleItem.id}
                      cubicle={cubicleItem}
                      onContinueBooking={onContinueBooking}
                    />
                  ))}
                </div>
              )}

              {message.disclaimer && (
                <p
                  data-testid="ai-availability-disclaimer"
                  className="text-[10px] text-[#6B7280] bg-[#F7F8FC] border border-[#E2E6F0] rounded-lg px-2.5 py-1.5 flex items-center gap-1.5 mt-1"
                >
                  <Info className="w-3.5 h-3.5 text-[#1C22CF] flex-shrink-0" />
                  <span>{message.disclaimer}</span>
                </p>
              )}
            </>
          )}
        </div>
      </div>
    </div>
  );
}
