import { Request, Response } from 'express';

import { unlinkAsync } from '../util/functions';
import { parseStatusAudience, sendStatus } from '../util/statusAudience';

function returnError(req: Request, res: Response, error: any) {
  req.logger.error(error);
  res
    .status(500)
    .json({ status: 'Error', message: 'Erro ao enviar status.', error: error });
}

async function returnSucess(res: Response, data: any) {
  res.status(201).json({ status: 'success', response: data, mapper: 'return' });
}

export async function sendTextStorie(req: Request, res: Response) {
  /**
     #swagger.tags = ["Status Stories"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["obj"] = {
      in: 'body',
      schema: {
        text: 'My new storie',
        options: { backgroundColor: '#0275d8', font: 2},
      }
     }
     #swagger.requestBody = {
      required: true,
      content: {
        'application/json': {
          schema: {
            type: 'object',
            properties: {
              text: { type: 'string' },
              options: { type: 'object' },
            },
            required: ['text'],
          },
          examples: {
            'Default': {
              value: {
                text: 'My new storie',
                options: { backgroundColor: '#0275d8', font: 2},
              },
            },
          },
        },
      },
    }
   */
  const { text, options } = req.body;
  const audience = parseStatusAudience(req.body);
  if (audience.error) return res.status(400).json({ message: audience.error });

  if (!text)
    return res.status(401).send({
      message: 'Text was not informed',
    });

  try {
    const results: any = [];
    results.push(
      await sendStatus(req.client, 'text', text, {
        ...(options || {}),
        contacts: audience.contacts,
      })
    );

    if (results.length === 0)
      return res.status(400).json('Error sending the text of stories');
    returnSucess(res, results);
  } catch (error) {
    returnError(req, res, error);
  }
}

export async function sendImageStorie(req: Request, res: Response) {
  /**
     #swagger.tags = ["Status Stories"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      content: {
        'application/json': {
          schema: {
            type: 'object',
            properties: {
              path: { type: 'string' },
            },
            required: ['path'],
          },
          examples: {
            'Default': {
              value: {
                path: 'Path of your image',
              },
            },
          },
        },
      },
    }
   */
  const { path, caption } = req.body;
  const audience = parseStatusAudience(req.body);
  if (audience.error) return res.status(400).json({ message: audience.error });
  if (caption !== undefined && typeof caption !== 'string')
    return res.status(400).json({ message: 'Invalid caption' });
  const options = { caption, contacts: audience.contacts };

  if (!path && !req.file)
    return res.status(401).send({
      message: 'Sending the image is mandatory',
    });

  const pathFile = path || req.file?.path;

  try {
    const results: any = [];
    results.push(await sendStatus(req.client, 'image', pathFile, options));

    if (results.length === 0)
      return res.status(400).json('Error sending the image of stories');
    returnSucess(res, results);
  } catch (error) {
    returnError(req, res, error);
  }
}

export async function sendVideoStorie(req: Request, res: Response) {
  /**
     #swagger.tags = ["Status Stories"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      content: {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              path: { type: "string" }
            },
            required: ["path"]
          },
          examples: {
            "Default": {
              value: {
                path: "Path of your video"
              }
            }
          }
        }
      }
    }
   */
  const { path, caption } = req.body;
  const audience = parseStatusAudience(req.body);
  if (audience.error) return res.status(400).json({ message: audience.error });
  if (caption !== undefined && typeof caption !== 'string')
    return res.status(400).json({ message: 'Invalid caption' });

  if (!path && !req.file)
    return res.status(401).send({
      message: 'Sending the Video is mandatory',
    });

  const pathFile = path || req.file?.path;

  try {
    const results: any = [];

    results.push(
      await sendStatus(req.client, 'video', pathFile, {
        caption,
        contacts: audience.contacts,
      })
    );

    if (results.length === 0) res.status(400).json('Error sending message');
    if (req.file) await unlinkAsync(pathFile);
    returnSucess(res, results);
  } catch (error) {
    returnError(req, res, error);
  }
}

/**
 * Return the currently cached, unexpired WhatsApp status messages in the shape
 * consumed by the LiteZapp native status window.
 */
export async function getStatusUpdates(req: Request, res: Response) {
  try {
    const response = await req.client.page.evaluate(async () => {
      const wpp = (window as any).WPP;
      const store =
        wpp?.whatsapp?.StatusV3Store ?? wpp?.whatsapp?.stores?.StatusV3Store;
      if (!store) {
        throw new Error(
          'A lista de Status não está disponível nesta versão do WhatsApp Web.'
        );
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
        value?._serialized ||
        (typeof value?.toString === 'function'
          ? value.toString()
          : String(value ?? ''));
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
      }> = [];

      for (const status of models) {
        const chatId = toId(status?.id);
        if (!chatId) continue;
        const allMessages = status?.getAllMsgs?.();
        const messages =
          asModels(allMessages).length > 0
            ? asModels(allMessages)
            : asModels(status?.msgs).length > 0
            ? asModels(status.msgs)
            : [];
        for (const message of messages) {
          const messageId = toId(message?.id);
          if (!messageId) continue;
          const type = String(message?.type ?? 'status');
          const timeValue = Number(message?.t ?? 0);
          const sender = message?.senderObj ?? status?.contact ?? {};
          const contact = String(
            message?.notifyName ||
              sender?.formattedName ||
              sender?.pushname ||
              sender?.name ||
              chatId
          );
          const text = String(
            message?.caption || message?.body || message?.text || ''
          );
          const media = Boolean(
            message?.isMedia ||
              [
                'image',
                'video',
                'audio',
                'ptt',
                'document',
                'sticker',
              ].includes(type)
          );
          // Melhor esforço: se o WhatsApp Web expuser um indicador de "já visualizei este
          // Status" (o nome exato do campo varia entre versões e não há como confirmar sem
          // acesso ao código-fonte do wa-js), manda isso também. O cliente nunca depende só
          // disto — ele mesmo registra localmente que viu, então um `false`/undefined aqui
          // não quebra nada, só deixa de refletir uma visualização feita direto no celular.
          let visto = false;
          try {
            visto = Boolean(
              message?.isViewed ??
                message?.viewed ??
                status?.isRead ??
                status?.viewed ??
                false
            );
          } catch (_) {
            /* melhor esforço: ignora e segue com false */
          }
          rows.push({
            contact,
            chatId,
            type,
            text,
            time:
              timeValue > 0
                ? new Date(timeValue * 1000).toLocaleTimeString(undefined, {
                    hour: '2-digit',
                    minute: '2-digit',
                  })
                : '',
            t: timeValue,
            messageId,
            media,
            visto,
          });
        }
      }

      return rows;
    });

    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error('[status-updates] ' + String(error?.message || error));
    return res.status(500).json({
      status: 'error',
      message:
        error?.message || 'Não foi possível carregar os Status do WhatsApp.',
    });
  }
}

/** Mark one status as viewed, after the user opens it in the native window. */
export async function markStatusRead(req: Request, res: Response) {
  const { chatId, statusId } = req.body ?? {};
  if (
    typeof chatId !== 'string' ||
    typeof statusId !== 'string' ||
    !chatId ||
    !statusId
  ) {
    return res.status(400).json({
      status: 'error',
      message: 'chatId e statusId são obrigatórios.',
    });
  }

  try {
    const response = await req.client.sendReadStatus(chatId, statusId);
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error('[status-read] ' + String(error?.message || error));
    return res.status(500).json({
      status: 'error',
      message:
        error?.message || 'O WhatsApp não confirmou a visualização do Status.',
    });
  }
}
