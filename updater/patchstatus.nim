## patchstatus.nim - código injetado no wppconnect-server para leitura e marcação de Status.
## PATCH_STATUS_TS      -> src/lzStatus.ts
## PATCH_STATUS_CTRL_TS -> fim de src/controller/statusController.ts

const
  MARCA_STATUS* = "statusV1"   ## força recompilação das rotas de Status quando atualizado

  ROTAS_STATUS* = [
    (rota: "status-updates", deRota: "all-chats", marcador: "DeviceController.getAllChats",
     deHandler: "DeviceController.getAllChats", paraHandler: "StatusController.getStatusUpdates"),
    (rota: "status-read", deRota: "send-text-storie", marcador: "StatusController.sendTextStorie",
     deHandler: "StatusController.sendTextStorie", paraHandler: "StatusController.markStatusRead")
  ]

  PATCH_STATUS_TS* = "import { Request, Response } from 'express';\n\nexport const LZ_STATUS_VER = '" & MARCA_STATUS & "';\n" & """

/**
 * Return the currently cached, unexpired WhatsApp status messages in the shape
 * consumed by the LiteZapp native status window.
 */
export async function lzGetStatusUpdates(req: Request, res: Response) {
  try {
    const response = await req.client.page.evaluate(async () => {
      const wpp = (window as any).WPP;
      const store = wpp?.whatsapp?.StatusV3Store ?? wpp?.whatsapp?.stores?.StatusV3Store;
      if (!store) {
        throw new Error('A lista de Status não está disponível nesta versão do WhatsApp Web.');
      }
      // WA-JS's getStatusList() currently reaches a WhatsApp Web helper that
      // can throw when containsAnyUnreadStatus is absent. Wake the same store
      // used by WhatsApp's Status view instead, then read its models directly.
      const asModels = (value: any): any[] => {
        if (Array.isArray(value)) return value;
        if (Array.isArray(value?.models)) return value.models;
        if (Array.isArray(value?._models)) return value._models;
        return [];
      };
      const lerCandidatos = (): any[] => {
        // Prefer the collection's own unexpired view. Some WA Web builds expose
        // a generic getModels() that is empty even while StatusV3Store has items.
        for (const read of [
          () => store.getUnexpired?.(),
          () => store.getModelsArray?.(),
          () => store.models,
          () => store._models,
          () => store.getModels?.(),
        ]) {
          try {
            const items = asModels(read());
            if (items.length > 0) return items;
          } catch (_) {
            // Try the next compatible shape exposed by this WhatsApp Web build.
          }
        }
        return [];
      };
      // store.sync() só DISPARA a sincronização; a loja ainda pode estar vazia quando ele
      // retorna (é por isso que a 1ª tentativa de abrir o Status, logo após o WhatsApp Web
      // carregar, às vezes vinha vazia, e só a 2ª — já com a loja "aquecida" — funcionava).
      // Tenta de novo por alguns segundos antes de aceitar "sem Status" como resposta final.
      let models: any[] = [];
      for (let tentativa = 0; tentativa < 6; tentativa++) {
        try {
          await store.sync?.();
        } catch (_) {
          // If sync is still settling, fall through and read whatever is already there.
        }
        models = lerCandidatos();
        if (models.length > 0) break;
        await new Promise((resolve) => setTimeout(resolve, 600));
      }
      const loadAllMessages = async (status: any) => {
        if (typeof status?.loadMore !== 'function') return;
        for (let i = 0; i < 40 && !status.noEarlierMsgs; i++) {
          const before = Number(status.msgsLength ?? status.msgs?.length ?? 0);
          try {
            await status.loadMore();
          } catch (_) {
            break;
          }
          const after = Number(status.msgsLength ?? status.msgs?.length ?? 0);
          if (after <= before && !status.isLoading) break;
        }
      };
      await Promise.all(models.map(loadAllMessages));
      const toId = (value: any): string =>
        value?._serialized || (typeof value?.toString === 'function' ? value.toString() : String(value ?? ''));
      const rows: Array<{
        contact: string;
        chatId: string;
        type: string;
        text: string;
        time: string;
        t: number;
        messageId: string;
        media: boolean;
        visto: boolean;
        backgroundColor: number;
        textColor: number;
      }> = [];

      const hasReadKey = (readKeys: any, keys: string[]): boolean => {
        if (!readKeys) return false;
        for (const key of keys) {
          if (!key) continue;
          try {
            if (typeof readKeys.has === 'function' && readKeys.has(key)) return true;
            if (typeof readKeys.get === 'function' && readKeys.get(key)) return true;
            if (Array.isArray(readKeys) && readKeys.includes(key)) return true;
            if (typeof readKeys === 'object' && (readKeys[key] || readKeys._index?.[key])) return true;
          } catch (_) {
            // Ignora formato incompatível de coleção no WhatsApp Web.
          }
        }
        return false;
      };

      for (const status of models) {
        const chatId = toId(status?.id);
        if (!chatId) continue;
        const allMessages = status?.getAllMsgs?.();
        const messages = asModels(allMessages).length > 0
          ? asModels(allMessages)
          : asModels(status?.msgs).length > 0
            ? asModels(status.msgs)
            : [];
        const contactRows: typeof rows = [];
        for (const message of messages) {
          const messageId = toId(message?.id);
          if (!messageId) continue;
          const shortId = typeof message?.id?.id === 'string' ? message.id.id : '';
          const keysToCheck = [messageId, shortId].filter(Boolean);
          const fromMe = Boolean(message?.id?.fromMe ?? message?.fromMe);
          const type = String(message?.type ?? 'status');
          const timeValue = Number(message?.t ?? 0);
          const sender = message?.senderObj ?? status?.contact ?? {};
          const contact = String(
            message?.notifyName || sender?.formattedName || sender?.pushname || sender?.name || chatId,
          );
          const text = String(message?.caption || message?.body || message?.text || '');
          const media = Boolean(
            message?.isMedia || ['image', 'video', 'audio', 'ptt', 'document', 'sticker'].includes(type),
          );
          let visto = false;
          try {
            visto = Boolean(
              message?.isViewed ||
                message?.viewed ||
                (!fromMe && typeof message?.ack === 'number' && message.ack >= 3) ||
                hasReadKey(status?.readKeys, keysToCheck) ||
                status?.isRead ||
                status?.viewed,
            );
          } catch (_) { /* melhor esforço: ignora e segue com false */ }
          const rawBg = message?.backgroundColor ?? message?.statusV3TextBg;
          const backgroundColor =
            typeof rawBg === 'number' && !Number.isNaN(rawBg) ? rawBg >>> 0 : 0;
          const rawFg = message?.textColor;
          const textColor =
            typeof rawFg === 'number' && !Number.isNaN(rawFg) ? rawFg >>> 0 : 0;
          contactRows.push({
            contact,
            chatId,
            type,
            text,
            time: timeValue > 0
              ? new Date(timeValue * 1000).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' })
              : '',
            t: timeValue,
            messageId,
            media,
            visto,
            backgroundColor,
            textColor,
          });
        }

        if (contactRows.length > 0) {
          const rawUnread =
            typeof status?.unreadCount === 'number' && !Number.isNaN(status.unreadCount)
              ? Math.max(0, Math.floor(status.unreadCount))
              : undefined;
          const hasUnreadFlag = typeof status?.hasUnread === 'boolean' ? status.hasUnread : undefined;
          const rawReadCount =
            typeof status?.readCount === 'number' && !Number.isNaN(status.readCount)
              ? Math.max(0, Math.floor(status.readCount))
              : undefined;

          let expectedRead = 0;
          if (hasUnreadFlag === false || rawUnread === 0) {
            expectedRead = contactRows.length;
          } else if (typeof rawUnread === 'number') {
            const unreadCapped = Math.min(contactRows.length, rawUnread);
            expectedRead = contactRows.length - unreadCapped;
          } else if (typeof rawReadCount === 'number') {
            expectedRead = Math.min(contactRows.length, rawReadCount);
          }

          if (expectedRead > 0) {
            let alreadyViewed = contactRows.filter((item) => item.visto).length;
            if (alreadyViewed < expectedRead) {
              const oldestFirst = contactRows
                .map((item, idx) => ({ item, idx }))
                .sort((a, b) => a.item.t - b.item.t || a.idx - b.idx);
              for (const entry of oldestFirst) {
                if (alreadyViewed >= expectedRead) break;
                if (!entry.item.visto) {
                  entry.item.visto = true;
                  alreadyViewed++;
                }
              }
            }
          }
          rows.push(...contactRows);
        }
      }

      return rows;
    });

    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error('[status-updates] ' + String(error?.message || error));
    return res.status(500).json({
      status: 'error',
      message: error?.message || 'Não foi possível carregar os Status do WhatsApp.',
    });
  }
}

/** Mark one status as viewed, after the user opens it in the native window. */
export async function lzMarkStatusRead(req: Request, res: Response) {
  const { chatId, statusId } = req.body ?? {};
  if (typeof chatId !== 'string' || typeof statusId !== 'string' || !chatId || !statusId) {
    return res.status(400).json({ status: 'error', message: 'chatId e statusId são obrigatórios.' });
  }

  try {
    const response = await req.client.sendReadStatus(chatId, statusId);
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error('[status-read] ' + String(statusId) + ': ' + String(error?.message || error));
    return res.status(500).json({
      status: 'error',
      message: error?.message || 'O WhatsApp não confirmou a visualização do Status.',
    });
  }
}
"""

  PATCH_STATUS_CTRL_TS* = """
const lzSt: any = require('../lzStatus');

export async function getStatusUpdates(req: Request, res: Response) {
  return lzSt.lzGetStatusUpdates(req, res);
}

export async function markStatusRead(req: Request, res: Response) {
  return lzSt.lzMarkStatusRead(req, res);
}
"""
