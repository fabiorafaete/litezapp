/*
 * Copyright 2021 WPPConnect Team
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
import { Chat } from '@wppconnect-team/wppconnect';
import * as crypto from 'crypto';
import { Request, Response } from 'express';
import * as fs from 'fs';
import * as https from 'https';
import * as path from 'path';
import { pipeline, Transform } from 'stream';
import { URL } from 'url';

import { lzChamada } from '../lzChamadas';
import { lzProgresso, MedidorEnvio } from '../lzProgresso';
import { deleteMessageWithResult } from '../util/deleteMessageWithResult';
import { contactToArray, unlinkAsync } from '../util/functions';

function returnSucess(res: any, session: any, phone: any, data: any) {
  res.status(201).json({
    status: 'Success',
    response: {
      message: 'Information retrieved successfully.',
      contact: phone,
      session: session,
      data: data,
    },
  });
}

function returnError(req: Request, res: Response, session: any, error: any) {
  req.logger.error(error);
  res.status(400).json({
    status: 'Error',
    response: {
      message: 'Error retrieving information',
      session: session,
      log: error,
    },
  });
}

export async function setProfileName(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Profile"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: false,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              name: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                name: "My new name",
              }
            },
          }
        }
      }
     }
   */
  const { name } = req.body;

  if (!name)
    res
      .status(400)
      .json({ status: 'error', message: 'Parameter name is required!' });

  try {
    const result = await req.client.setProfileName(name);
    res.status(200).json({ status: 'success', response: result });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on set profile name.',
      error: error,
    });
  }
}

export async function showAllContacts(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Contacts"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const contacts = await req.client.getAllContacts();
    res.status(200).json({ status: 'success', response: contacts });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error fetching contacts',
      error: error,
    });
  }
}

export async function getAllChats(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
   * #swagger.summary = 'Deprecated in favor of 'list-chats'
   * #swagger.deprecated = true
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getAllChats();
    res
      .status(200)
      .json({ status: 'success', response: response, mapper: 'chat' });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on get all chats' });
  }
}

export async function listChats(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
   * #swagger.summary = 'Retrieve a list of chats'
   * #swagger.description = 'This body is not required. Not sent body to get all chats or filter.'
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: false,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              id: { type: "string" },
              count: { type: "number" },
              direction: { type: "string" },
              onlyGroups: { type: "boolean" },
              onlyUsers: { type: "boolean" },
              onlyNewsletter: { type: "boolean" },
              onlyCommunities: { type: "boolean" },
              onlyArchived: { type: "boolean" },
              ignoreGroupMetadata: { type: "boolean" },
              onlyWithUnreadMessage: { type: "boolean" },
              withLabels: { type: "array" },
            }
          },
          examples: {
            "All options - Edit this": {
              value: {
                id: "<chatId>",
                count: 20,
                direction: "after",
                onlyGroups: false,
                onlyUsers: false,
                onlyWithUnreadMessage: false,
                withLabels: []
              }
            },
            "All chats": {
              value: {
              }
            },
            "Chats group": {
              value: {
                onlyGroups: true,
              }
            },
            "Only with unread messages": {
              value: {
                onlyWithUnreadMessage: false,
              }
            },
            "Paginated results": {
              value: {
                id: "<chatId>",
                count: 20,
                direction: "after",
              }
            },
          }
        }
      }
     }
   */
  try {
    const {
      id,
      count,
      direction,
      onlyGroups,
      onlyUsers,
      onlyNewsletter,
      onlyCommunities,
      onlyArchived,
      ignoreGroupMetadata,
      onlyWithUnreadMessage,
      withLabels,
    } = req.body;

    const response = await req.client.listChats({
      id: id,
      count: count,
      direction: direction,
      onlyGroups: onlyGroups,
      onlyUsers: onlyUsers,
      onlyNewsletter: onlyNewsletter,
      onlyCommunities: onlyCommunities,
      onlyArchived: onlyArchived,
      ignoreGroupMetadata: ignoreGroupMetadata,
      onlyWithUnreadMessage: onlyWithUnreadMessage,
      withLabels: withLabels,
    });

    res.status(200).json(response);
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on get all chats' });
  }
}

export async function getChatsLastMessages(req: Request, res: Response) {
  const page = (req.client as any)?.page;
  if (!page) {
    return res.status(500).json({
      status: 'error',
      message: 'Página do WhatsApp Web indisponível',
    });
  }

  try {
    const response = await page.evaluate(async () => {
      const W: any = (window as any).WPP;
      const out: any[] = [];
      if (!W?.chat) return out;

      let chats: any[] = [];
      try {
        chats = (await W.chat.list({ count: 200 })) || [];
      } catch (e) {}

      for (const chat of chats) {
        const id = chat?.id?._serialized || chat?.id;
        if (!id) continue;

        let message: any = null;
        try {
          message =
            typeof chat?.getPreviewMessage === 'function'
              ? chat.getPreviewMessage()
              : chat?.previewMessage;
        } catch (e) {}
        if (!message) {
          try {
            message = chat?.msgs?.last?.();
          } catch (e) {}
        }
        if (!message) {
          const key = chat?.lastReceivedKey;
          const messageId = key?._serialized || key?.id;
          if (messageId) {
            try {
              message = W.whatsapp?.MsgStore?.get?.(messageId);
            } catch (e) {}
            if (!message) {
              try {
                message = await W.chat.getMessageById(messageId);
              } catch (e) {}
            }
          }
        }
        if (!message) continue;

        out.push({
          id: String(id),
          body: String(message.body || ''),
          caption: String(message.caption || ''),
          type: String(message.type || ''),
          mimetype: String(message.mimetype || ''),
          fromMe: !!message.id?.fromMe,
          ack: message.ack ?? null,
          duration: Number(message.duration || 0),
          sender: String(
            message.id?.fromMe
              ? ''
              : message.notifyName ||
                  message.senderObj?.pushname ||
                  message.senderObj?.formattedName ||
                  message.senderObj?.name ||
                  ''
          ),
          senderId: String(
            message.id?.fromMe
              ? ''
              : message.author?._serialized || message.author || ''
          ),
        });
      }
      return out;
    });

    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: 'Error on get chats last messages',
      error: String(error),
    });
  }
}

export async function getAllChatsWithMessages(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
   * #swagger.summary = 'Deprecated in favor of list-chats'
   * #swagger.deprecated = true
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.listChats();
    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on get all chats whit messages',
      error: e,
    });
  }
}
/**
 * Depreciado em favor de getMessages
 */
export async function getAllMessagesInChat(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999'
     }
     #swagger.parameters["isGroup"] = {
      schema: 'false'
     }
     #swagger.parameters["includeMe"] = {
      schema: 'true'
     }
     #swagger.parameters["includeNotifications"] = {
      schema: 'true'
     }
   */
  try {
    const { phone } = req.params;
    const {
      isGroup = false,
      includeMe = true,
      includeNotifications = true,
    } = req.query;

    let response;
    for (const contato of contactToArray(phone, isGroup as boolean)) {
      response = await req.client.getAllMessagesInChat(
        contato,
        includeMe as boolean,
        includeNotifications as boolean
      );
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on get all messages in chat',
      error: e,
    });
  }
}

export async function getAllNewMessages(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getAllNewMessages();
    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on get all messages in chat',
      error: e,
    });
  }
}

export async function getAllUnreadMessages(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getAllUnreadMessages();
    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on get all messages in chat',
      error: e,
    });
  }
}

export async function getChatById(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999@c.us'
     }
     #swagger.parameters["isGroup"] = {
      schema: 'false'
     }
   */
  const { phone } = req.params;
  const { isGroup = false, isNewsletter = false, isLid = false } = req.query;

  try {
    let result = {} as Chat;
    for (const contato of contactToArray(
      phone as string,
      isGroup as boolean,
      isNewsletter as boolean,
      isLid as boolean
    )) {
      result = await req.client.getChatById(contato);
    }

    res.status(200).json(result);
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error changing chat by Id',
      error: e,
    });
  }
}

export async function getMessageById(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["messageId"] = {
      required: true,
      schema: '<message_id>'
     }
   */
  const session = req.session;
  const { messageId } = req.params;

  try {
    const result = await req.client.getMessageById(messageId);

    returnSucess(res, session, (result as any).chatId.user, result);
  } catch (error) {
    returnError(req, res, session, error);
  }
}

export async function getBatteryLevel(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getBatteryLevel();
    res.status(200).json({ status: 'Success', response: response });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error retrieving battery status',
      error: e,
    });
  }
}

export async function getHostDevice(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getHostDevice();
    const phoneNumber = await req.client.getWid();
    res.status(200).json({
      status: 'success',
      response: { ...response, phoneNumber },
      mapper: 'device',
    });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Erro ao recuperar dados do telefone',
      error: e,
    });
  }
}

export async function getPhoneNumber(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const phoneNumber = await req.client.getWid();
    res
      .status(200)
      .json({ status: 'success', response: phoneNumber, mapper: 'device' });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error retrieving phone number',
      error: e,
    });
  }
}

export async function getBlockList(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getBlockList();
    const blocked = response.map((contato: any) => {
      return { phone: contato ? contato.split('@')[0] : '' };
    });

    res.status(200).json({ status: 'success', response: blocked });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error retrieving blocked contact list',
      error: e,
    });
  }
}

function normalizeBlocklistContactId(phone: unknown): string | null {
  const digits = String(phone ?? '')
    .split('@')[0]
    .replace(/\D/g, '');
  if (digits.length < 8 || digits.length > 15) return null;
  return `${digits}@c.us`;
}

export async function deleteChat(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: false,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
              }
            },
          }
        }
      }
     }
   */
  const { phone } = req.body;
  const session = req.session;

  try {
    const results: any = {};
    for (const contato of phone) {
      results[contato] = await req.client.deleteChat(contato);
    }
    returnSucess(res, session, phone, results);
  } catch (error) {
    returnError(req, res, session, error);
  }
}
export async function deleteAllChats(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const chats = await req.client.getAllChats();
    for (const chat of chats) {
      await req.client.deleteChat((chat as any).chatId);
    }
    res.status(200).json({ status: 'success' });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on delete all chats',
      error: error,
    });
  }
}

export async function clearChat(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     
     #swagger.requestBody = {
      required: false,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
              }
            },
          }
        }
      }
     }
   */
  const { phone } = req.body;
  const session = req.session;

  try {
    const results: any = {};
    for (const contato of phone) {
      results[contato] = await req.client.clearChat(contato);
    }
    returnSucess(res, session, phone, results);
  } catch (error) {
    returnError(req, res, session, error);
  }
}

export async function clearAllChats(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const chats = await req.client.getAllChats();
    for (const chat of chats) {
      await req.client.clearChat(`${(chat as any).chatId}`);
    }
    res.status(201).json({ status: 'success' });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on clear all chats', error: e });
  }
}

export async function archiveChat(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     
     #swagger.requestBody = {
      required: false,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              value: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                value: true,
              }
            },
          }
        }
      }
     }
   */
  const { phone, value = true } = req.body;

  try {
    const response = await req.client.archiveChat(`${phone}`, value);
    res.status(201).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on archive chat', error: e });
  }
}

export async function archiveAllChats(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const chats = await req.client.getAllChats();
    for (const chat of chats) {
      await req.client.archiveChat(`${(chat as any).chatId}`, true);
    }
    res.status(201).json({ status: 'success' });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on archive all chats',
      error: e,
    });
  }
}

export async function getAllChatsArchiveds(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Chat"]
   * #swagger.description = 'Retrieves all archived chats.'
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const chats = await req.client.getAllChats();
    const archived = [] as any;
    for (const chat of chats) {
      if (chat.archive === true) {
        archived.push(chat);
      }
    }
    res.status(201).json(archived);
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on archive all chats',
      error: e,
    });
  }
}
export async function deleteMessage(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     
     #swagger.requestBody = {
      required: false,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              messageId: { type: "string" },
              onlyLocal: { type: "boolean" },
              deleteMediaInDevice: { type: "boolean" },
            }
          },
          examples: {
            "Delete message to all": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                messageId: "<messageId>",
                deleteMediaInDevice: true,
              }
            },
            "Delete message only me": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                messageId: "<messageId>",
              }
            },
          }
        }
      }
     }
   */
  const { phone, messageId, deleteMediaInDevice, onlyLocal } = req.body;

  try {
    if (!Array.isArray(phone) || phone.length !== 1 || !messageId) {
      return res
        .status(400)
        .json({ status: 'error', message: 'Provide one phone and messageId' });
    }
    const result = await deleteMessageWithResult(
      req.client.page,
      phone[0],
      messageId,
      deleteMediaInDevice,
      onlyLocal
    );
    return res.status(200).json({ status: 'success', response: result });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on delete message', error: e });
  }
}
export async function reactMessage(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: false,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              msgId: { type: "string" },
              reaction: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                msgId: "<messageId>",
                reaction: "😜",
              }
            },
          }
        }
      }
     }
   */
  const { msgId, reaction } = req.body;

  try {
    await req.client.sendReactionToMessage(msgId, reaction);

    res
      .status(200)
      .json({ status: 'success', response: { message: 'Reaction sended' } });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on send reaction to message',
      error: e,
    });
  }
}

export async function reply(req: Request, res: Response) {
  /**
   * #swagger.deprecated=true
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              messageid: { type: "string" },
              text: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
              phone: "5521999999999",
              isGroup: false,
              messageid: "<messageId>",
              text: "Text to reply",
              }
            },
          }
        }
      }
     }
   */
  const { phone, text, messageid } = req.body;

  try {
    const response = await req.client.reply(`${phone}@c.us`, text, messageid);
    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error replying message', error: e });
  }
}

export async function forwardMessages(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              messageId: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                messageId: "<messageId>",
              }
            },
          }
        }
      }
     }
   */
  const { phone, messageId, isGroup = false } = req.body;

  try {
    const contacts = contactToArray(phone, isGroup);
    let response;

    for (const contact of contacts) {
      response = await req.client.forwardMessagesV2(contact, messageId);
    }

    res.status(201).json({ status: 'success', response });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error forwarding message', error: e });
  }
}

export async function markUnseenMessage(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
              }
            },
          }
        }
      }
     }
   */
  const { phone } = req.body;

  try {
    await req.client.markUnseenMessage(`${phone}`);
    res
      .status(200)
      .json({ status: 'success', response: { message: 'unseen checked' } });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on mark unseen', error: e });
  }
}

export async function blockContact(req: Request, res: Response) {
  /**
     #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
              phone: "5521999999999",
              isGroup: false,
              }
            },
          }
        }
      }
     }
   */
  const contactId = normalizeBlocklistContactId(req.body?.phone);
  if (!contactId) {
    return res.status(400).json({
      status: 'error',
      message: 'A valid contact phone number is required',
    });
  }

  try {
    await req.client.blockContact(contactId);
    res
      .status(200)
      .json({ status: 'success', response: { message: 'Contact blocked' } });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on block contact', error: e });
  }
}

export async function unblockContact(req: Request, res: Response) {
  /**
     #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
              phone: "5521999999999",
              isGroup: false,
              }
            },
          }
        }
      }
     }
   */
  const contactId = normalizeBlocklistContactId(req.body?.phone);
  if (!contactId) {
    return res.status(400).json({
      status: 'error',
      message: 'A valid contact phone number is required',
    });
  }

  try {
    await req.client.unblockContact(contactId);
    res
      .status(200)
      .json({ status: 'success', response: { message: 'Contact UnBlocked' } });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on unlock contact', error: e });
  }
}

export async function pinChat(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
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
        $phone: '5521999999999',
        $isGroup: false,
        $state: true,
      }
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              state: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
              phone: "5521999999999",
              state: true,
              }
            },
          }
        }
      }
     }
   */
  const { phone, state } = req.body;

  try {
    for (const contato of phone) {
      await req.client.pinChat(contato, state === 'true', false);
    }

    res
      .status(200)
      .json({ status: 'success', response: { message: 'Chat fixed' } });
  } catch (e: any) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: e.text || 'Error on pin chat',
      error: e,
    });
  }
}

export async function setProfilePic(req: Request, res: Response) {
  /**
     #swagger.tags = ["Profile"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.consumes = ['multipart/form-data']  
      #swagger.parameters['file'] = {
          in: 'formData',
          type: 'file',
          required: 'true',
      }
   */
  if (!req.file)
    res
      .status(400)
      .json({ status: 'Error', message: 'File parameter is required!' });

  try {
    const { path: pathFile } = req.file as any;

    await req.client.setProfilePic(pathFile);
    await unlinkAsync(pathFile);

    res.status(200).json({
      status: 'success',
      response: { message: 'Profile photo successfully changed' },
    });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error changing profile photo',
      error: e,
    });
  }
}

export async function getUnreadMessages(req: Request, res: Response) {
  /**
     #swagger.deprecated=true
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getUnreadMessages(false, false, true);
    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', response: 'Error on open list', error: e });
  }
}

export async function getChatIsOnline(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999',
     }
   */
  const { phone } = req.params;
  try {
    const response = await req.client.getChatIsOnline(`${phone}@c.us`);
    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      response: 'Error on get chat is online',
      error: e,
    });
  }
}

export async function getLastSeen(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999',
     }
   */
  const { phone } = req.params;
  try {
    const response = await req.client.getLastSeen(`${phone}@c.us`);

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      response: 'Error on get chat last seen',
      error: error,
    });
  }
}

export async function getListMutes(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["type"] = {
      schema: 'all',
     }
   */
  const { type = 'all' } = req.params;
  try {
    const response = await req.client.getListMutes(type);

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      response: 'Error on get list mutes',
      error: error,
    });
  }
}

export async function loadAndGetAllMessagesInChat(req: Request, res: Response) {
  /**
     #swagger.deprecated=true
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999'
     }
     #swagger.parameters["includeMe"] = {
      schema: 'true'
     }
     #swagger.parameters["includeNotifications"] = {
      schema: 'false'
     }
   */
  const { phone, includeMe = true, includeNotifications = false } = req.params;
  try {
    const response = await req.client.loadAndGetAllMessagesInChat(
      `${phone}@c.us`,
      includeMe as boolean,
      includeNotifications as boolean
    );

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res
      .status(500)
      .json({ status: 'error', response: 'Error on open list', error: error });
  }
}
export async function getMessages(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999@c.us'
     }
     #swagger.parameters["count"] = {
      schema: '20'
     }
     #swagger.parameters["direction"] = {
      schema: 'before'
     }
     #swagger.parameters["id"] = {
      schema: '<message_id_to_use_direction>'
     }
   */
  const { phone } = req.params;
  const { count = 20, direction = 'before', id = null } = req.query;
  try {
    const response = await req.client.getMessages(`${phone}`, {
      count: parseInt(count as string),
      direction: direction.toString() as any,
      id: id as string,
    });
    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res
      .status(401)
      .json({ status: 'error', response: 'Error on open list', error: e });
  }
}

export async function sendContactVcard(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              name: { type: "string" },
              contactsId: { type: "array" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                name: 'Name of contact',
                contactsId: ['5521999999999'],
              }
            },
          }
        }
      }
     }
   */
  const { phone, contactsId, name = null, isGroup = false } = req.body;
  try {
    let response;
    for (const contato of contactToArray(phone, isGroup)) {
      response = await req.client.sendContactVcard(
        `${contato}`,
        contactsId,
        name
      );
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on send contact vcard',
      error: error,
    });
  }
}

export async function sendMute(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
    #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              time: { type: "number" },
              type: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                time: 1,
                type: 'hours',
              }
            },
          }
        }
      }
     }
   */
  const { phone, time, type = 'hours', isGroup = false } = req.body;

  try {
    let response;
    for (const contato of contactToArray(phone, isGroup)) {
      response = await req.client.sendMute(`${contato}`, time, type);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on send mute', error: error });
  }
}

export async function sendSeen(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
              }
            },
          }
        }
      }
     }
   */
  const { phone } = req.body;
  const session = req.session;

  try {
    const results: any = [];
    for (const contato of phone) {
      results.push(await req.client.sendSeen(contato));
    }
    returnSucess(res, session, phone, results);
  } catch (error) {
    returnError(req, res, session, error);
  }
}

export async function setChatState(req: Request, res: Response) {
  /**
     #swagger.deprecated=true
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              chatstate: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                chatstate: "1",
              }
            },
          }
        }
      }
     }
   */
  const { phone, chatstate, isGroup = false } = req.body;

  try {
    let response;
    for (const contato of contactToArray(phone, isGroup)) {
      response = await req.client.setChatState(`${contato}`, chatstate);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on send chat state',
      error: error,
    });
  }
}

export async function setTemporaryMessages(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              value: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                value: true,
              }
            },
          }
        }
      }
     }
   */
  const { phone, value = true, isGroup = false } = req.body;

  try {
    let response;
    for (const contato of contactToArray(phone, isGroup)) {
      response = await req.client.setTemporaryMessages(`${contato}`, value);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on set temporary messages',
      error: error,
    });
  }
}

export async function setTyping(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              value: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                value: true,
              }
            },
          }
        }
      }
     }
   */
  const { phone, value = true, isGroup = false } = req.body;
  try {
    let response;
    for (const contato of contactToArray(phone, isGroup)) {
      if (value) response = await req.client.startTyping(contato);
      else response = await req.client.stopTyping(contato);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on set typing', error: error });
  }
}

export async function setRecording(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              phone: { type: "string" },
              isGroup: { type: "boolean" },
              duration: { type: "number" },
              value: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                phone: "5521999999999",
                isGroup: false,
                duration: 5,
                value: true,
              }
            },
          }
        }
      }
     }
   */
  const { phone, value = true, duration, isGroup = false } = req.body;
  try {
    let response;
    for (const contato of contactToArray(phone, isGroup)) {
      if (value) response = await req.client.startRecording(contato, duration);
      else response = await req.client.stopRecording(contato);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on set recording',
      error: error,
    });
  }
}

export async function checkNumberStatus(req: Request, res: Response) {
  /**
     #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999'
     }
   */
  const { phone } = req.params;
  try {
    let response;
    for (const contato of contactToArray(phone, false)) {
      response = await req.client.checkNumberStatus(`${contato}`);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on check number status',
      error: error,
    });
  }
}

export async function getContact(req: Request, res: Response) {
  /**
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999'
     }
   */
  const { phone = true } = req.params;
  try {
    let response;
    for (const contato of contactToArray(phone as string, false)) {
      response = await req.client.getContact(contato);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on get contact', error: error });
  }
}

export async function getAllContacts(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Contact"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
   */
  try {
    const response = await req.client.getAllContacts();

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on get all constacts',
      error: error,
    });
  }
}

export async function getNumberProfile(req: Request, res: Response) {
  /**
     #swagger.deprecated=true
     #swagger.tags = ["Chat"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999'
     }
   */
  const { phone = true } = req.params;
  try {
    let response;
    for (const contato of contactToArray(phone as string, false)) {
      response = await req.client.getNumberProfile(contato);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on get number profile',
      error: error,
    });
  }
}

export async function getProfilePicFromServer(req: Request, res: Response) {
  /**
     #swagger.tags = ["Contact"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999'
     }
   */
  const { phone = true } = req.params;
  const { isGroup = false } = req.query;
  try {
    let response;
    for (const contato of contactToArray(phone as string, isGroup as boolean)) {
      response = await req.client.getProfilePicFromServer(contato);
    }

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on  get profile pic',
      error: error,
    });
  }
}

export async function getStatus(req: Request, res: Response) {
  /**
     #swagger.tags = ["Contact"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["phone"] = {
      schema: '5521999999999'
     }
   */
  const { phone = true } = req.params;
  try {
    let response;
    for (const contato of contactToArray(phone as string, false)) {
      response = await req.client.getStatus(contato);
    }
    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on  get status', error: error });
  }
}

/** Lista Status ativos sem abrir a mídia nem emitir recibo de visualização. */
export async function listStatusUpdates(req: Request, res: Response) {
  const page = (req.client as any).page;
  if (!page)
    return res.status(500).json({
      status: 'error',
      message: 'Página do WhatsApp Web indisponível',
    });
  try {
    const response = await page.evaluate(async () => {
      const W: any = (window as any).WPP;
      const store: any = W?.whatsapp?.StatusV3Store;
      if (!store)
        throw new Error(
          'A lista de Status não está disponível nesta versão do WhatsApp Web.'
        );
      let statuses: any[] = [];
      try {
        const r = await store.getUnexpired?.();
        if (Array.isArray(r)) statuses = r;
        else if (r?.models) statuses = r.models;
      } catch (_) {}
      if (!statuses.length)
        statuses =
          typeof store.getModelsArray === 'function'
            ? store.getModelsArray()
            : store.models || [];
      const attrs = (x: any) => x?.attributes || x || {};
      const wid = (x: any) =>
        typeof x === 'string'
          ? x
          : x?._serialized ||
            x?.serialized ||
            x?.$1 ||
            (x &&
            typeof x.toString === 'function' &&
            x.toString() !== '[object Object]'
              ? x.toString()
              : '');
      const out: any[] = [];
      for (const status of statuses) {
        const s: any = attrs(status);
        const chatId = wid(s.id || s.chatId || s.contact);
        if (
          !chatId ||
          chatId === 'status@broadcast' ||
          chatId.endsWith('@broadcast')
        )
          continue;
        let name = chatId.split('@')[0];
        try {
          const chat: any =
            W.chat?.get?.(chatId) || W.whatsapp?.ChatStore?.get?.(chatId);
          const c = attrs(chat);
          name = String(
            c.name || c.formattedTitle || c.pushname || c.notifyName || name
          );
        } catch (_) {}
        let msgs: any[] = [];
        try {
          const r = await status.getAllMsgs?.();
          if (Array.isArray(r)) msgs = r;
          else if (r?.models) msgs = r.models;
        } catch (_) {}
        if (!msgs.length && Array.isArray(s.msgs)) msgs = s.msgs;
        for (const msg of msgs) {
          if (out.length >= 80) break;
          const m: any = attrs(msg);
          const rawType = String(m.type || m.subtype || 'status');
          const type =
            (
              {
                chat: 'Texto',
                image: 'Foto',
                video: 'Vídeo',
                gif: 'GIF',
                audio: 'Áudio',
                ptt: 'Mensagem de voz',
                sticker: 'Figurinha',
              } as any
            )[rawType] || 'Status (' + rawType + ')';
          const text = String(m.body || m.caption || m.text || '').slice(
            0,
            500
          );
          const ts = Number(m.t || m.timestamp || m.msgTimestamp || s.t || 0);
          const ms = ts > 1000000000000 ? ts : ts * 1000;
          const key: any = m.id;
          const messageId =
            typeof key === 'string'
              ? key
              : String(key?._serialized || key?.toString?.() || '');
          out.push({
            contact: name,
            chatId,
            type,
            text,
            time: ts ? new Date(ms).toLocaleString('pt-BR') : '',
            messageId,
            media: [
              'image',
              'video',
              'gif',
              'audio',
              'ptt',
              'sticker',
            ].includes(rawType),
          });
        }
      }
      return out;
    });
    res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error(error);
    res
      .status(500)
      .json({ status: 'error', message: error?.message || String(error) });
  }
}

export async function setProfileStatus(req: Request, res: Response) {
  /**
     #swagger.tags = ["Profile"]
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
        $status: 'My new status',
      }
     }
     
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              status: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                status: "My new status",
              }
            },
          }
        }
      }
     }
   */
  const { status } = req.body;
  try {
    const response = await req.client.setProfileStatus(status);

    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on set profile status' });
  }
}
export async function rejectCall(req: Request, res: Response) {
  /**
     #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              callId: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                callId: "<callid>",
              }
            },
          }
        }
      }
     }
   */
  const { callId } = req.body;
  try {
    const response = await req.client.rejectCall(callId);

    res.status(200).json({ status: 'success', response: response });
  } catch (e) {
    req.logger.error(e);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on rejectCall', error: e });
  }
}

export async function starMessage(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              messageId: { type: "string" },
              star: { type: "boolean" },
            }
          },
          examples: {
            "Default": {
              value: {
                messageId: "5521999999999",
                star: true,
              }
            },
          }
        }
      }
     }
   */
  const { messageId, star = true } = req.body;
  try {
    const response = await req.client.starMessage(messageId, star);

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: (error as any)?.message || 'Error on star message',
      error: String(error),
    });
  }
}

export async function getReactions(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["messageId"] = {
      schema: '<messageId>'
     }
   */
  const messageId = req.params.id;
  try {
    const response = await req.client.getReactions(messageId);

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      message: 'Error on get reactions',
      error: error,
    });
  }
}

export async function getVotes(req: Request, res: Response) {
  /**
     #swagger.tags = ["Messages"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["messageId"] = {
      schema: '<messageId>'
     }
   */
  const messageId = req.params.id;
  try {
    const response = await req.client.getVotes(messageId);

    res.status(200).json({ status: 'success', response: response });
  } catch (error) {
    req.logger.error(error);
    res
      .status(500)
      .json({ status: 'error', message: 'Error on get votes', error: error });
  }
}
export async function chatWoot(req: Request, res: Response): Promise<any> {
  /**
     #swagger.tags = ["Misc"]
     #swagger.description = 'You can point your Chatwoot to this route so that it can perform functions.'
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.requestBody = {
      required: true,
      "@content": {
        "application/json": {
          schema: {
            type: "object",
            properties: {
              event: { type: "string" },
              private: { type: "string" },
            }
          },
          examples: {
            "Default": {
              value: {
                messageId: "conversation_status_changed",
                private: "false",
              }
            },
          }
        }
      }
     }
   */
  const client: any = req.client;
  if (!client || client.status !== 'CONNECTED')
    return res
      .status(409)
      .json({ status: 'error', message: 'Session is not connected' });
  try {
    if (!(await client.isConnected()))
      return res
        .status(409)
        .json({ status: 'error', message: 'Session is not connected' });
    const event = req.body.event;
    const is_private = req.body.private || req.body.is_private;

    if (
      event == 'conversation_status_changed' ||
      event == 'conversation_resolved' ||
      is_private
    ) {
      return res
        .status(200)
        .json({ status: 'success', message: 'Success on receive chatwoot' });
    }

    const {
      message_type,
      phone = req.body.conversation.meta.sender.phone_number.replace('+', ''),
      message = req.body.conversation.messages[0],
    } = req.body;

    if (event !== 'message_created' || message_type !== 'outgoing')
      return res
        .status(200)
        .json({ status: 'success', message: 'Success on receive chatwoot' });
    for (const contato of contactToArray(phone, false)) {
      if (message_type == 'outgoing') {
        if (message.attachments) {
          const base_url = `${
            client.config.chatWoot.baseURL
          }/${message.attachments[0].data_url.substring(
            message.attachments[0].data_url.indexOf('/rails/') + 1
          )}`;

          // Check if attachments is Push-to-talk and send this
          if (message.attachments[0].file_type === 'audio') {
            await client.sendPtt(
              `${contato}`,
              base_url,
              'Voice Audio',
              message.content
            );
          } else {
            await client.sendFile(
              `${contato}`,
              base_url,
              'file',
              message.content
            );
          }
        } else {
          await client.sendText(contato, message.content);
        }
      }
    }
    res
      .status(200)
      .json({ status: 'success', message: 'Success on  receive chatwoot' });
  } catch (e) {
    console.log(e);
    res.status(400).json({
      status: 'error',
      message: 'Error on  receive chatwoot',
      error: e,
    });
  }
}
export async function getPlatformFromMessage(req: Request, res: Response) {
  /**
   * #swagger.tags = ["Misc"]
     #swagger.autoBody=false
     #swagger.security = [{
            "bearerAuth": []
     }]
     #swagger.parameters["session"] = {
      schema: 'NERDWHATS_AMERICA'
     }
     #swagger.parameters["messageId"] = {
      schema: '<messageId>'
     }
   */
  try {
    const result = await req.client.getPlatformFromMessage(
      req.params.messageId
    );
    res.status(200).json(result);
  } catch (e) {
    req.logger.error(e);
    res.status(500).json({
      status: 'error',
      message: 'Error on get get platform from message',
      error: e,
    });
  }
}

export async function getPresenceInfo(req: Request, res: Response) {
  const { phone } = req.params;
  const rawId = phone.includes('@') ? phone : phone + '@c.us';
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(async (id0: string) => {
      const W: any = (window as any).WPP;
      const out: any = {
        isOnline: null,
        lastSeen: null,
        state: null,
        tried: [],
      };
      const ids: string[] = [];
      const add = (x: any) => {
        const s = x && (x._serialized || String(x));
        if (s && !ids.includes(s)) ids.push(s);
      };
      add(id0);
      try {
        const entry = await W.contact?.getPnLidEntry?.(id0);
        if (entry) {
          add(entry.lid);
          add(entry.phoneNumber);
        }
      } catch (e) {}

      const store = W.whatsapp?.PresenceStore;
      for (const id of ids) {
        const info: any = { id };
        try {
          const wid = W.whatsapp.WidFactory.createWid(id);
          let p: any = store?.get?.(wid);
          if (!p && store?.find) p = await store.find(wid);
          info.has = !!p;
          if (p) {
            const a = p.attributes || p;
            info.keys = Object.keys(a || {});
            info.t = p.t ?? a.t ?? p.chatstate?.t ?? null;
            info.isOnline = p.isOnline ?? a.isOnline ?? null;
            info.type = p.chatstate?.type ?? a.state ?? null;
            if (out.lastSeen == null && info.t) out.lastSeen = Number(info.t);
            if (out.isOnline == null && typeof info.isOnline === 'boolean')
              out.isOnline = info.isOnline;
            if (out.state == null && info.type) out.state = String(info.type);
          }
          try {
            const f = W.chat?.getLastSeen;
            if (f) info.fnLast = await f.call(W.chat, id);
          } catch (e) {
            info.fnLastErr = String(e);
          }
          if (out.lastSeen == null && typeof info.fnLast === 'number')
            out.lastSeen = info.fnLast;
        } catch (e) {
          info.err = String(e);
        }
        out.tried.push(info);
      }
      if (out.lastSeen && out.lastSeen > 9999999999)
        out.lastSeen = Math.floor(out.lastSeen / 1000);
      return out;
    }, rawId);
    res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    res.status(500).json({
      status: 'error',
      response: 'Error on get presence info',
      error: String(error),
    });
  }
}

export async function pinMessage(req: Request, res: Response) {
  const { phone, messageId, pin = true, duration = 'SevenDays' } = req.body;
  if (!messageId) {
    return res
      .status(400)
      .json({ status: 'error', message: 'Parameter messageId is required' });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(
      async (
        chatId: string,
        msgId: string,
        doPin: boolean,
        durNome: string
      ) => {
        const W: any = (window as any).WPP;
        if (!W?.chat) throw new Error('WPP.chat indisponível');
        // Em builds novas do WhatsApp Web o MsgKey expõe o id serializado como "$1" em vez de "_serialized".
        const sid = (k: any): string => {
          try {
            return (
              (typeof k === 'string' ? k : k?._serialized ?? k?.$1 ?? '') || ''
            );
          } catch (e) {
            return '';
          }
        };
        const curto = (e: any): string =>
          String(e?.message || e)
            .split('\n')[0]
            .slice(0, 80);

        // 1) Resolve a mensagem real. O id do app pode ter sufixo (_out/_in) que o WhatsApp Web não reconhece.
        const semSufixo = msgId.replace(/_(out|in)$/i, '');
        const partes = semSufixo.split('_'); // fromMe_chat_hash
        let msg: any = null;
        for (const c of [msgId, semSufixo]) {
          if (msg) break;
          try {
            const m = await W.chat.getMessageById(c);
            if (m && m.id) msg = m;
          } catch (e) {}
        }
        if (!msg && partes.length >= 3) {
          for (const cid of [partes[1], chatId]) {
            if (msg || !cid) continue;
            try {
              const msgs: any[] = await W.chat.getMessages(cid, { count: 300 });
              msg =
                (msgs || []).find(
                  (m: any) =>
                    m?.id?.id === partes[2] || sid(m?.id) === semSufixo
                ) || null;
            } catch (e) {}
          }
        }
        if (!msg) {
          // Desafixar uma mensagem que já foi apagada: não há mais o que desafixar, a fixação some com ela.
          if (!doPin)
            return {
              pinned: false,
              id: semSufixo,
              via: 'ausente',
              ver: 'pinV36',
            };
          throw new Error('Mensagem não encontrada no WhatsApp Web: ' + msgId);
        }
        const idReal: string = sid(msg.id) || semSufixo;

        // 2) Enums do WhatsApp Web (exportados pelo wa-js em WPP.whatsapp.enums).
        const enums: any = W.whatsapp?.enums || {};
        const enumDur: any = enums.PinExpiryDurationOption?.[durNome];
        const tipoPin: any = doPin
          ? enums.PIN_STATE?.PIN ?? 1
          : enums.PIN_STATE?.UNPIN ?? 2;
        const okEnum: any = enums.SendMsgResult?.OK;
        const sucesso = (via: string) => ({
          pinned: doPin,
          id: idReal,
          via,
          ver: 'pinV36',
        });
        const erros: string[] = [];

        // 3) Caminho principal (assinatura nova do WhatsApp Web): sendPinInChatMsg({ msg, pinType, pinExpiryDurationOption }).
        //    O pinMsg do wa-js 4.8.2 ainda chama com argumentos soltos e quebra no getChat.
        const fnPin: any =
          W.whatsapp?.functions?.sendPinInChatMsg ||
          W.whatsapp?.sendPinInChatMsg;
        if (typeof fnPin === 'function') {
          for (const d of doPin && enumDur !== undefined
            ? [enumDur, undefined]
            : [undefined]) {
            try {
              const args: any = { msg, pinType: tipoPin };
              if (d !== undefined) args.pinExpiryDurationOption = d;
              const r: any = await fnPin(args);
              const resultado: any = r?.messageSendResult;
              if (
                resultado !== undefined &&
                okEnum !== undefined &&
                resultado !== okEnum
              ) {
                erros.push('resultado ' + String(resultado));
                continue;
              }
              return sucesso('sendPinInChatMsg');
            } catch (e: any) {
              erros.push('sendPinInChatMsg: ' + curto(e));
            }
          }
        } else {
          erros.push('sendPinInChatMsg não existe');
        }

        // 4) Reserva: pinMsg/unpinMsg do wa-js, para quando uma versão nova dele corrigir a chamada.
        try {
          let r: any;
          if (doPin)
            r =
              enumDur !== undefined
                ? await W.chat.pinMsg(idReal, true, enumDur)
                : await W.chat.pinMsg(idReal, true);
          else
            r =
              typeof W.chat.unpinMsg === 'function'
                ? await W.chat.unpinMsg(idReal)
                : await W.chat.pinMsg(idReal, false);
          if (r !== false) return sucesso('wa-js');
          erros.push('wa-js: retornou false');
        } catch (e: any) {
          erros.push('wa-js: ' + curto(e));
        }

        throw new Error(
          'Não foi possível ' +
            (doPin ? 'fixar' : 'desafixar') +
            '. wajs=' +
            String(W.version || '?') +
            ' wa=' +
            String((window as any).Debug?.VERSION || '?') +
            ' enumDur=' +
            (enumDur !== undefined) +
            ' PIN_STATE=' +
            !!enums.PIN_STATE +
            '. Tentativas -> ' +
            erros.join(' | ')
        );
      },
      String(phone || ''),
      messageId,
      Boolean(pin),
      String(duration || 'SevenDays')
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: error?.message || String(error),
      error: String(error),
    });
  }
}

export async function starMessageWa(req: Request, res: Response) {
  const { phone, messageId, star = true } = req.body;
  if (!messageId) {
    return res
      .status(400)
      .json({ status: 'error', message: 'Parameter messageId is required' });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(
      async (chatId: string, msgId: string, doStar: boolean) => {
        const W: any = (window as any).WPP;
        const semSufixo = msgId.replace(/_(out|in)$/i, '');
        const partes = semSufixo.split('_');
        const chatDaMsg = partes.length >= 3 ? partes[1] : chatId;
        let msg: any = null;
        for (const c of [msgId, semSufixo]) {
          try {
            const m = await W.chat.getMessageById(c);
            if (m && m.id) {
              msg = m;
              break;
            }
          } catch (e) {}
        }
        if (!msg)
          throw new Error('Mensagem não encontrada no WhatsApp Web: ' + msgId);
        let chatModel: any = null;
        try {
          chatModel = await W.chat.get(chatDaMsg);
        } catch (e) {}

        // A função antiga do wppconnect (sendStarMsgs) não existe mais. Procura as atuais pelo nome.
        const achar = (obj: any): [string, any][] => {
          const out: [string, any][] = [];
          try {
            for (const k of Object.keys(obj || {})) {
              if (/star/i.test(k) && typeof obj[k] === 'function')
                out.push([k, obj[k]]);
            }
          } catch (e) {}
          return out;
        };
        const fontes: [string, any][] = [
          ['chat', W.chat],
          ['functions', W.whatsapp?.functions],
          ['whatsapp', W.whatsapp],
        ];
        const tentativasEstrela: string[] = [];
        const nomes: string[] = [];
        for (const [fonte, obj] of fontes) {
          for (const [nome, fn] of achar(obj)) {
            nomes.push(fonte + '.' + nome);
            const formas: any[][] = [
              [chatModel, [msg], doStar],
              [[msg], doStar],
              [msg, doStar],
            ];
            for (const args of formas) {
              try {
                const r = await fn.apply(obj, args);
                return { starred: doStar, via: fonte + '.' + nome, result: r };
              } catch (e: any) {
                tentativasEstrela.push(
                  fonte +
                    '.' +
                    nome +
                    ': ' +
                    String(e?.message || e).split('\n')[0]
                );
              }
            }
          }
        }
        throw new Error(
          'Não foi possível ' +
            (doStar ? 'favoritar' : 'desfavoritar') +
            '. Funções encontradas: ' +
            (nomes.join(', ') || 'nenhuma') +
            '. Tentativas -> ' +
            tentativasEstrela.slice(0, 6).join(' | ')
        );
      },
      String(phone || ''),
      messageId,
      Boolean(star)
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: error?.message || String(error),
      error: String(error),
    });
  }
}

export async function getPinnedMessages(req: Request, res: Response) {
  const { phone } = req.params;
  const LIMITE_TEXTO_MS = 1500;
  const LIMITE_PASSO_MS = 2000;
  const LIMITE_TOTAL_MS = 6000;
  let timer: any = null;
  try {
    const page = (req.client as any).page;
    const limiteTotal = new Promise<never>((_, rejeitar) => {
      timer = setTimeout(
        () =>
          rejeitar(
            new Error(
              'Tempo esgotado (' +
                LIMITE_TOTAL_MS +
                ' ms) lendo as fixadas no WhatsApp Web'
            )
          ),
        LIMITE_TOTAL_MS
      );
    });
    const leitura: Promise<any> = page.evaluate(
      async (chatId: string, limTexto: number, limPasso: number) => {
        try {
          const W: any = (window as any).WPP;
          const diag: any = { lido: false, cobreDesde: 0 };
          const store = W?.whatsapp?.PinInChatStore;

          const ESGOTOU: any = { esgotou: true };
          const comLimite = (fn: () => any, ms: number): Promise<any> =>
            new Promise((resolve) => {
              const t = setTimeout(() => resolve(ESGOTOU), ms);
              Promise.resolve()
                .then(fn)
                .then(
                  (v: any) => {
                    clearTimeout(t);
                    resolve(v);
                  },
                  () => {
                    clearTimeout(t);
                    resolve(null);
                  }
                );
            });

          const sid = (k: any): string => {
            try {
              if (!k) return '';
              if (typeof k === 'string') return k;
              return (
                k._serialized ||
                k.$1 ||
                (typeof k.toString === 'function' &&
                k.toString() !== '[object Object]'
                  ? k.toString()
                  : '')
              );
            } catch (e) {
              return '';
            }
          };

          const idsChat = new Set<string>([chatId]);
          const entry: any = await comLimite(
            () => W.contact?.getPnLidEntry?.(chatId),
            limPasso
          );
          if (entry && entry !== ESGOTOU) {
            if (entry.lid) idsChat.add(sid(entry.lid));
            if (entry.phoneNumber) idsChat.add(sid(entry.phoneNumber));
          }

          const attrs = (it: any): any => it?.attributes || it;
          const cidDe = (a: any): string => {
            const direto =
              sid(a?.chatId) ||
              sid(a?.parentMsgKey?.remote) ||
              sid(a?.msgKey?.remote);
            if (direto) return direto;
            const pk = sid(a?.parentMsgKey) || sid(a?.msgKey) || sid(a?.id);
            const p = pk.split('_');
            return p.length >= 3 && p[1].indexOf('@') >= 0 ? p[1] : '';
          };
          const colecao = W?.whatsapp?.PinInChatCollection;
          const daConversa = (): any[] => {
            const achados: any[] = [];
            for (const fonte of [store, colecao]) {
              if (!fonte) continue;
              const todos: any[] =
                typeof fonte.getModelsArray === 'function'
                  ? fonte.getModelsArray()
                  : Array.isArray(fonte.models)
                  ? fonte.models
                  : [];
              for (const it of todos) {
                if (idsChat.has(cidDe(attrs(it))) && achados.indexOf(it) < 0)
                  achados.push(it);
              }
            }
            return achados;
          };

          // FONTE 1: PinInChatStore em memória (com Wid para @c.us e @lid)
          let items = daConversa();
          if (items.length === 0 && store) {
            const wids: any[] = [];
            for (const cid of Array.from(idsChat)) {
              try {
                const w = W.whatsapp?.WidFactory?.createWid?.(cid);
                if (w) wids.push(w);
              } catch (e) {}
            }
            for (const w of wids) {
              if (items.length > 0) break;
              for (const [nome, arg] of [
                ['byChatId', w],
                ['findQuery', { chatId: w }],
              ] as [string, any][]) {
                if (items.length > 0 || typeof store[nome] !== 'function')
                  continue;
                const r = await comLimite(() => store[nome](arg), limPasso);
                if (Array.isArray(r) && r.length > 0) items = r;
              }
              if (items.length === 0 && typeof store.find === 'function')
                await comLimite(() => store.find(w), limPasso);
              if (items.length === 0) items = daConversa();
            }
          }

          const tipoUnpin: any = W.whatsapp?.enums?.PIN_STATE?.UNPIN ?? 2;
          const paraSeg = (v: any): number => {
            const n = Number(v) || 0;
            return n > 100000000000 ? Math.floor(n / 1000) : n;
          };
          const DURACOES = [86400, 604800, 2592000];
          const segDur = (d: number): number =>
            DURACOES.indexOf(d / 1000) >= 0 ? d / 1000 : d; // ms -> s
          const ROTULOS: any = {
            image: 'Imagem',
            video: 'Vídeo',
            ptt: 'Mensagem de voz',
            audio: 'Áudio',
            document: 'Documento',
            sticker: 'Figurinha',
            location: 'Localização',
            vcard: 'Contato compartilhado',
            poll_creation: 'Enquete',
          };

          // FONTE 2: IndexedDB (model-storage -> stores de pin-in-chat)
          const lerPinDoIndexedDB = (): Promise<{
            ok: boolean;
            itens: any[];
          }> =>
            new Promise((resolve) => {
              const tmo = setTimeout(
                () => resolve({ ok: false, itens: [] }),
                limPasso
              );
              const fim = (res: { ok: boolean; itens: any[] }) => {
                clearTimeout(tmo);
                resolve(res);
              };
              const falha = () => fim({ ok: false, itens: [] });
              try {
                const req: any = (window as any).indexedDB.open(
                  'model-storage'
                );
                req.onupgradeneeded = () => {
                  try {
                    req.transaction.abort();
                  } catch (e) {}
                };
                req.onerror = falha;
                req.onsuccess = () => {
                  const db: any = req.result;
                  try {
                    const nomes: string[] = Array.from(
                      db.objectStoreNames as any
                    ) as string[];
                    const pinNomes = nomes.filter((n: string) =>
                      /pin/i.test(n)
                    );
                    if (pinNomes.length === 0) {
                      db.close();
                      return falha();
                    }
                    const pReq = (r: any): Promise<any> =>
                      new Promise((res) => {
                        r.onsuccess = () => res(r.result);
                        r.onerror = () => res(null);
                      });
                    (async () => {
                      const achados: any[] = [];
                      for (const nome of pinNomes) {
                        const todos: any[] =
                          (await pReq(
                            db
                              .transaction(nome, 'readonly')
                              .objectStore(nome)
                              .getAll()
                          )) || [];
                        for (const reg of todos) {
                          if (reg && idsChat.has(cidDe(reg))) achados.push(reg);
                        }
                      }
                      db.close();
                      fim({ ok: true, itens: achados });
                    })().catch(() => {
                      try {
                        db.close();
                      } catch (e) {}
                      falha();
                    });
                  } catch (e) {
                    try {
                      db.close();
                    } catch (e2) {}
                    falha();
                  }
                };
              } catch (e) {
                falha();
              }
            });

          if (items.length === 0) {
            const idb = await lerPinDoIndexedDB();
            if (idb.ok) {
              items = idb.itens;
              diag.lido = true;
            }
          } else {
            diag.lido = true;
          }

          // FONTE 3 (fallback): notificações "pinned_message" no MsgStore
          const extras: any[] = [];
          if (items.length === 0 && !diag.lido) {
            try {
              const MS: any = W.whatsapp?.MsgStore;
              const ehNotif = (m: any): boolean => {
                const tp = String(attrs(m)?.type || '');
                return tp === 'pinned_message' || tp === 'pin_message';
              };
              const doChat = (m: any): boolean => {
                const a0 = attrs(m);
                return (
                  idsChat.has(sid(a0?.id?.remote)) || idsChat.has(sid(a0?.from))
                );
              };
              const msgsDaConversa = (): any[] => {
                const todos: any[] =
                  typeof MS?.getModelsArray === 'function'
                    ? MS.getModelsArray()
                    : Array.isArray(MS?.models)
                    ? MS.models
                    : [];
                return todos.filter(doChat);
              };
              let doChatAgora = msgsDaConversa();
              let notifs: any[] = doChatAgora.filter(ehNotif);
              const cacheScan: any =
                (window as any).__litePinScan ||
                ((window as any).__litePinScan = {});
              if (
                notifs.length === 0 &&
                Date.now() - (cacheScan[chatId] || 0) > 60000
              ) {
                cacheScan[chatId] = Date.now();
                const carregadas: any = await comLimite(
                  () => W.chat.getMessages(chatId, { count: 100 }),
                  limPasso
                );
                if (Array.isArray(carregadas)) {
                  doChatAgora = msgsDaConversa();
                  notifs = doChatAgora.filter(ehNotif);
                  if (notifs.length === 0) notifs = carregadas.filter(ehNotif);
                }
              }
              const tMin = doChatAgora.reduce((mn: number, m: any) => {
                const tt = paraSeg(attrs(m)?.t);
                return tt > 0 && (mn === 0 || tt < mn) ? tt : mn;
              }, 0);
              const resolver = async (cands: string[]): Promise<any> => {
                for (const c of cands) {
                  let m: any = null;
                  try {
                    m = MS?.get?.(c);
                  } catch (e) {}
                  if (!m) {
                    const r: any = await comLimite(
                      () => W.chat.getMessageById(c),
                      limTexto
                    );
                    if (r && r !== ESGOTOU) m = r;
                  }
                  if (m && attrs(m)?.id) return m;
                }
                return null;
              };
              const limite30d = Math.floor(Date.now() / 1000) - 2592000;
              const porAlvo: any = {};
              let semAlvo = 0;
              for (const n of notifs) {
                const an = attrs(n);
                const tn = paraSeg(an?.t);
                if (tn > 0 && tn < limite30d) continue;
                let alvo: any = null;
                for (const kk of [
                  n.pinParentKey,
                  an?.pinParentKey,
                  n.quotedMsgKey,
                ]) {
                  const ik = sid(kk);
                  if (!ik) continue;
                  const r0: any = await resolver([
                    ik,
                    ik.replace(/_(out|in)$/i, ''),
                  ]);
                  if (r0 && sid(attrs(r0).id) !== sid(an?.id)) {
                    alvo = r0;
                    break;
                  }
                }
                if (!alvo) {
                  semAlvo++;
                  continue;
                }
                const idAlvo = sid(attrs(alvo).id);
                if (!idAlvo || (porAlvo[idAlvo] && porAlvo[idAlvo].t >= tn))
                  continue;
                porAlvo[idAlvo] = {
                  t: tn,
                  tipo: an?.pinMessageType,
                  dur: Number(an?.pinExpiryDuration) || 0,
                };
              }
              for (const idAlvo of Object.keys(porAlvo)) {
                const x = porAlvo[idAlvo];
                if (x.tipo !== undefined && x.tipo === tipoUnpin) continue;
                const dur = segDur(x.dur);
                const expiresAt =
                  DURACOES.indexOf(dur) >= 0 ? x.t + dur : x.t + 604800;
                if (expiresAt > 0 && expiresAt < Math.floor(Date.now() / 1000))
                  continue;
                extras.push({ id: idAlvo, pinnedAt: x.t, expiresAt });
              }
              if (doChatAgora.length > 0 && semAlvo === 0) {
                diag.lido = true;
                diag.cobreDesde = tMin;
              }
            } catch (e) {}
          }

          // Consolida o último estado de cada mensagem
          const agoraSeg = Math.floor(Date.now() / 1000);
          const mapaAtivas: any = {};
          for (const it of items) {
            const a = attrs(it);
            const msgId = sid(a?.parentMsgKey) || sid(a?.msgKey) || sid(a?.id);
            if (!msgId) continue;
            const pinnedAt = paraSeg(
              a?.senderTimestampMs || a?.timestamp || a?.t
            );
            const prev = mapaAtivas[msgId];
            if (prev && prev.pinnedAt > pinnedAt) continue;

            const pinType = a?.pinType ?? a?.type;
            if (
              pinType === tipoUnpin ||
              String(pinType).toLowerCase() === 'unpin'
            ) {
              mapaAtivas[msgId] = { unpin: true, pinnedAt };
              continue;
            }
            const dur = segDur(
              Number(
                a?.pinExpiryDuration ||
                  a?.pinExpiryTimestamp ||
                  a?.expiryTimestamp ||
                  0
              )
            );
            let expiresAt = 0;
            if (DURACOES.indexOf(dur) >= 0)
              expiresAt = pinnedAt > 0 ? pinnedAt + dur : 0;
            else if (dur > 0) expiresAt = paraSeg(dur);
            if (expiresAt > 0 && expiresAt < agoraSeg) continue;
            mapaAtivas[msgId] = { id: msgId, pinnedAt, expiresAt };
          }
          const ativas: any[] = Object.keys(mapaAtivas)
            .map((k: string) => mapaAtivas[k])
            .filter((x: any) => !x.unpin);
          for (const x of extras) {
            if (!ativas.some((y: any) => y.id === x.id)) ativas.push(x);
          }

          const lerTexto = async (msgId: string): Promise<any> => {
            try {
              let m: any = null;
              try {
                m = W.whatsapp?.MsgStore?.get?.(msgId);
              } catch (e) {}
              if (!m) {
                m = await comLimite(
                  () => W.chat.getMessageById(msgId),
                  limTexto
                );
                if (m === ESGOTOU) return null;
              }
              if (!m) return null;
              const tipo = String(m.type || '');
              let text = '';
              if (tipo === 'revoked') text = 'Mensagem apagada';
              else if (tipo === 'chat') text = String(m.body || '');
              else if (ROTULOS[tipo])
                text =
                  ROTULOS[tipo] + (m.caption ? ': ' + String(m.caption) : '');
              else text = 'Mensagem';
              const author = String(
                m.senderObj?.pushname ||
                  m.senderObj?.formattedName ||
                  m.notifyName ||
                  ''
              );
              return { text, author, fromMe: !!m.id?.fromMe };
            } catch (e) {
              return null;
            }
          };
          const textos: any[] = await Promise.all(
            ativas.map((x: any) => lerTexto(x.id))
          );

          const out: any[] = ativas.map((x: any, i: number) => {
            const t = textos[i];
            return {
              id: x.id,
              pinnedAt: x.pinnedAt,
              expiresAt: x.expiresAt,
              text: String(t?.text || '').slice(0, 200),
              author: String(t?.author || '').slice(0, 80),
              fromMe: !!t?.fromMe,
            };
          });
          return JSON.stringify({ itens: out, diag });
        } catch (e) {
          return JSON.stringify({
            itens: [],
            diag: { lido: false, erroNavegador: String(e) },
          });
        }
      },
      phone,
      LIMITE_TEXTO_MS,
      LIMITE_PASSO_MS
    );
    leitura.catch(() => undefined);

    const bruto: any = await Promise.race([leitura, limiteTotal]);
    const r: any = typeof bruto === 'string' ? JSON.parse(bruto) : bruto;
    const itens: any[] = Array.isArray(r?.itens) ? r.itens : [];
    const diag: any = r?.diag || {};
    if (diag.erroNavegador)
      req.logger.error(
        '[pinned-messages] ' + phone + ': ' + diag.erroNavegador
      );
    return res.status(200).json({ status: 'success', response: itens, diag });
  } catch (error: any) {
    const esgotou = /Tempo esgotado/.test(String(error?.message || error));
    req.logger.error(error);
    return res.status(esgotou ? 504 : 500).json({
      status: 'error',
      message: error?.message || String(error),
      error: String(error),
    });
  } finally {
    if (timer) clearTimeout(timer);
  }
}

export async function muteChatWa(req: Request, res: Response) {
  const { phone, isGroup = false, duration } = req.body;
  const segundos = Number(duration);
  if (!phone || !Number.isFinite(segundos) || segundos <= 0) {
    return res.status(400).json({
      status: 'error',
      message: 'Parameters phone and duration (seconds) are required',
    });
  }
  try {
    const page = (req.client as any).page;
    const response: any[] = [];
    for (const contato of contactToArray(phone, isGroup)) {
      response.push(
        await page.evaluate(
          async (chatId: string, dur: number) => {
            const W: any = (window as any).WPP;
            if (!W?.chat?.mute) throw new Error('WPP.chat.mute indisponível');
            const r = await W.chat.mute(chatId, { duration: dur });
            return {
              id: chatId,
              isMuted: !!r?.isMuted,
              expiration: r?.expiration ?? null,
            };
          },
          `${contato}`,
          segundos
        )
      );
    }
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: (error as any)?.message || 'Error on mute chat',
      error: String(error),
    });
  }
}

export async function unmuteChatWa(req: Request, res: Response) {
  const { phone, isGroup = false } = req.body;
  if (!phone) {
    return res
      .status(400)
      .json({ status: 'error', message: 'Parameter phone is required' });
  }
  try {
    const page = (req.client as any).page;
    const response: any[] = [];
    for (const contato of contactToArray(phone, isGroup)) {
      response.push(
        await page.evaluate(async (chatId: string) => {
          const W: any = (window as any).WPP;
          if (!W?.chat?.unmute) throw new Error('WPP.chat.unmute indisponível');
          await W.chat.unmute(chatId);
          return { id: chatId, isMuted: false };
        }, `${contato}`)
      );
    }
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: (error as any)?.message || 'Error on unmute chat',
      error: String(error),
    });
  }
}

export const lzComunidadeC6 = 1; // versão do patch de comunidade: mude o nome (C4, C5...) junto com o check em patchCompilado
export async function communityInfoWa(req: Request, res: Response) {
  const { phone, parent } = req.body;
  if (!phone || !parent) {
    return res.status(400).json({
      status: 'error',
      message: 'Parameters phone (avisos) and parent (comunidade) are required',
    });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(
      async (avisos: string, pai: string) => {
        const W: any = (window as any).WPP;
        const ws: any = W?.whatsapp;
        const wid = (x: any): any =>
          x == null
            ? null
            : x._serialized ?? (x.toString ? x.toString() : String(x));
        const itens = (a: any): any[] => {
          if (a == null) return [];
          if (Array.isArray(a)) return a;
          if (a.models) return a.models;
          if (a instanceof Map) return Array.from(a.values());
          if (typeof a.forEach === 'function') {
            const r: any[] = [];
            a.forEach((v: any) => r.push(v));
            return r;
          }
          for (const k of [
            'subgroups',
            'groups',
            'linkedGroups',
            'unjoinedSubgroups',
            'data',
          ]) {
            if (a[k] != null && a[k] !== a) {
              const r = itens(a[k]);
              if (r.length) return r;
            }
          }
          return [];
        };
        const resumo = (x: any): any => {
          if (x == null) return { tipo: String(x) };
          const o: any = { tipo: typeof x, ctor: x?.constructor?.name ?? null };
          if (Array.isArray(x)) o.len = x.length;
          else if (x.models) o.len = x.models.length;
          else if (x instanceof Map) o.len = x.size;
          else if (typeof x === 'object')
            o.chaves = Object.keys(x).slice(0, 12);
          return o;
        };
        const tenta = async (f: () => any): Promise<any> => {
          try {
            return await f();
          } catch (e) {
            return null;
          }
        };
        const metaDe = (id: any): any => {
          try {
            return ws?.GroupMetadataStore?.get?.(String(id));
          } catch (e) {
            return null;
          }
        };
        const out: any = {
          avisos,
          parent: pai,
          souAdmin: null,
          joined: [],
          unjoined: [],
          erros: [],
        };
        await tenta(() => W.group.ensureGroupAndParticipants(avisos));
        if (pai !== avisos)
          await tenta(() => W.group.ensureGroupAndParticipants(pai));
        const admAvisos = await tenta(() => W.group.iAmAdmin(avisos));
        const admPai =
          pai !== avisos ? await tenta(() => W.group.iAmAdmin(pai)) : null;
        const conhecidos = [admAvisos, admPai].filter(
          (v: any) => typeof v === 'boolean'
        );
        out.souAdminAvisos = typeof admAvisos === 'boolean' ? admAvisos : null;
        out.souAdminComunidade = typeof admPai === 'boolean' ? admPai : null;
        out.souAdmin = conhecidos.length
          ? conhecidos.some((v: any) => v === true)
          : null;
        const gm: any = metaDe(pai);
        if (!gm) {
          out.erros.push('metadata da comunidade indisponível');
          return out;
        }
        const vistos = new Set<string>([String(avisos), String(pai)]);
        for (const it of itens(gm.joinedSubgroups)) {
          const id = String(wid(it?.id ?? it));
          if (vistos.has(id)) continue;
          vistos.add(id);
          out.joined.push({
            id,
            nome: metaDe(id)?.subject ?? it?.subject ?? it?.name ?? id,
          });
        }
        out.diag = [];
        const tentativas: Array<[string, () => any]> = [
          [
            'getUnjoinedSubgroupsMetadata',
            () => gm.getUnjoinedSubgroupsMetadata(),
          ],
          [
            'unjoinedSubgroupsQueryPromise',
            () => gm.unjoinedSubgroupsQueryPromise,
          ],
          ['unjoinedSubgroups', () => gm.unjoinedSubgroups],
          ['getSubgroupsMetadata', () => gm.getSubgroupsMetadata()],
        ];
        for (const [nome, fn] of tentativas) {
          if (out.unjoined.length > 0) break;
          try {
            const r = await fn();
            const lista = itens(r);
            out.diag.push({ fn: nome, ...resumo(r), itens: lista.length });
            for (const it of lista) {
              const id = String(wid(it?.id ?? it?.groupJid ?? it?.jid ?? it));
              if (vistos.has(id) || id === 'null' || !id.includes('@'))
                continue;
              vistos.add(id);
              out.unjoined.push({
                id,
                nome:
                  it?.subject ??
                  it?.name ??
                  it?.title ??
                  metaDe(id)?.subject ??
                  id,
              });
            }
          } catch (e) {
            out.diag.push({ fn: nome, erro: String((e as any)?.message || e) });
          }
        }
        const w: any = window as any;
        w.__lzCom = w.__lzCom || {};
        if (
          out.unjoined.length === 0 &&
          !(w.__lzCom[pai] && Date.now() - w.__lzCom[pai] < 120000)
        ) {
          w.__lzCom[pai] = Date.now(); // não repete a consulta a cada abertura da comunidade
          // Consulta interna do WhatsApp Web (a mesma que a tela da comunidade faz): preenche os grupos não participantes.
          const req: any = w.require;
          const modulo = (n: string): any => {
            try {
              return req(n);
            } catch (e) {
              return null;
            }
          };
          const comTempo = (p: any, ms: number): Promise<any> =>
            Promise.race([
              Promise.resolve(p),
              new Promise((_, rej) =>
                setTimeout(() => rej(new Error('tempo esgotado')), ms)
              ),
            ]);
          const nomeItem = (it: any, id: string): any => {
            try {
              const v = modulo(
                'WAWebUnjoinedSubgroupMetadataGetters'
              )?.getSubject?.(it);
              if (v) return v;
            } catch (e) {
              /* segue */
            }
            return (
              it?.subject ?? it?.name ?? it?.title ?? metaDe(id)?.subject ?? id
            );
          };
          const coletar = (lista: any[], origem: string) => {
            for (const it of lista) {
              const id = String(wid(it?.id ?? it?.groupJid ?? it?.jid ?? it));
              if (vistos.has(id) || id === 'null' || !id.endsWith('@g.us'))
                continue;
              vistos.add(id);
              out.unjoined.push({ id, nome: nomeItem(it, id), origem });
            }
          };
          const consultas: Array<[string, string, any[]]> = [
            [
              'WAWebQuerySubGroupAction',
              'queryAndUpdateSubgroupsMetadata',
              [gm.id],
            ],
            ['WAWebMexFetchAllSubgroupsJob', 'mexFetchAllSubgroups', [gm.id]],
            ['WAWebGroupQuerySubGroupsJob', 'querySubgroup', [gm.id]],
            [
              'WAWebUpdateSubgroupsCommunityAction',
              'getUnjoinedSubgroups',
              [gm.id],
            ],
          ];
          for (const [mod, fn, args] of consultas) {
            if (out.unjoined.length > 0) break;
            const nomeCompleto = mod + '.' + fn;
            try {
              const m = modulo(mod);
              if (!m || typeof m[fn] !== 'function') {
                out.diag.push({ fn: nomeCompleto, erro: 'função inexistente' });
                continue;
              }
              const r = await comTempo(m[fn](...args), 5000);
              const lista = itens(r);
              const entrada: any = {
                fn: nomeCompleto,
                ...resumo(r),
                itens: lista.length,
              };
              try {
                if (lista[0] != null)
                  entrada.amostra = JSON.stringify(lista[0]).slice(0, 300);
              } catch (e) {
                /* referência circular */
              }
              out.diag.push(entrada);
              // a consulta atualiza o armazenamento interno: lê de novo os não participantes
              let nao2: any[] = [];
              try {
                nao2 = itens(await gm.getUnjoinedSubgroupsMetadata());
              } catch (e) {
                nao2 = [];
              }
              if (nao2.length === 0) nao2 = itens(gm.unjoinedSubgroups);
              coletar(nao2, 'armazenamento');
              if (out.unjoined.length === 0) coletar(lista, nomeCompleto);
            } catch (e) {
              out.diag.push({
                fn: nomeCompleto,
                erro: String((e as any)?.message || e),
              });
            }
          }
        }
        return out;
      },
      `${phone}`,
      `${parent}`
    );
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: (error as any)?.message || 'Error on community info',
      error: String(error),
    });
  }
}

export async function communityJoinWa(req: Request, res: Response) {
  const { phone } = req.body;
  if (!phone) {
    return res
      .status(400)
      .json({ status: 'error', message: 'Parameter phone is required' });
  }
  try {
    const page = (req.client as any).page;
    const response = await page.evaluate(async (gid: string) => {
      const W: any = (window as any).WPP;
      const codigo = await W.group.getInviteCode(gid);
      if (!codigo) throw new Error('sem código de convite para este grupo');
      const r: any = await W.group.join(codigo);
      return {
        id: gid,
        pendente: !!(r && r.pendingApproval),
        resultado: r ?? null,
      };
    }, `${phone}`);
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: (error as any)?.message || 'Error on community join',
      error: String(error),
    });
  }
}

export async function sendLocalFile(req: Request, res: Response) {
  const {
    phone,
    path: filePath,
    filename,
    caption = '',
    type = 'auto',
    progressUrl = '',
    progressTag = '',
  } = req.body || {};
  if (!phone || !filePath) {
    return res.status(400).json({
      status: 'error',
      message: 'Parameters phone and path are required',
    });
  }
  if (!fs.existsSync(filePath)) {
    return res
      .status(404)
      .json({ status: 'error', message: 'Arquivo não encontrado no disco' });
  }
  const page = (req.client as any)?.page;
  if (!page) {
    return res.status(500).json({
      status: 'error',
      message: 'Página do WhatsApp Web indisponível',
    });
  }
  const inputId =
    '__wpp_up_' + Date.now() + '_' + Math.floor(Math.random() * 10000);
  const tag = String(progressTag || '');
  const esperaMs = Math.max(
    0,
    Math.min(Number(req.body?.waitMs || 0), 7200000)
  );
  const inicioSeg = Math.floor(Date.now() / 1000);
  let tamArquivo = 0;
  try {
    tamArquivo = fs.statSync(filePath).size;
  } catch (e) {}
  const medidor: any =
    progressUrl && tag ? new MedidorEnvio(progressUrl, tag, tamArquivo) : null;

  let handle: any = null;
  let timerTick: any = null;
  let timerMsg: any = null;
  let parar = false;
  let lendoMsg = false;
  let idReal = '';
  let ackMsg = NaN;
  let estagio = '';
  let msgAusente = 0;
  const ESGOTOU = {};

  const limitar = async (p: Promise<any>, ms: number): Promise<any> => {
    let t: any = null;
    try {
      return await Promise.race([
        p,
        new Promise((r) => {
          t = setTimeout(() => r(ESGOTOU), ms);
        }),
      ]);
    } finally {
      if (t) clearTimeout(t);
    }
  };

  const lerMsg = async (): Promise<any> => {
    const leitura: Promise<any> = page
      .evaluate(
        (id: string, tg: string, desde: number, nome: string) => {
          try {
            const w: any = window as any;
            const store: any = w.WPP?.whatsapp?.MsgStore;
            if (!store) return null;
            w.__lzUp = w.__lzUp || {};
            const antes: string[] = (w.__lzSnap && w.__lzSnap[tg]) || [];
            const chave = id || w.__lzUp[tg];
            let m: any = chave ? store.get?.(chave) : null;
            if (!m) {
              const todas: any[] = store.getModelsArray
                ? store.getModelsArray()
                : [];
              for (
                let i = todas.length - 1, n = 0;
                i >= 0 && n < 300;
                i--, n++
              ) {
                const x: any = todas[i];
                if (
                  !x?.id?.fromMe ||
                  !x.mediaData ||
                  Number(x.t || 0) < desde - 30
                )
                  continue;
                const sid = x.id?._serialized || String(x.id);
                if (antes.indexOf(sid) >= 0) continue;
                const fn = String(x.filename || '');
                if (nome && fn && fn !== nome) continue;
                m = x;
                break;
              }
              if (m) w.__lzUp[tg] = m.id?._serialized || String(m.id);
            }
            if (!m) return { achou: false };
            const md: any = m.mediaData || {};
            const tam = Number(m.size || md.size || md.fileSize || 0);
            return {
              achou: true,
              id: m.id?._serialized || '',
              ack: Number(m.ack),
              estagio: String(md.mediaStage || ''),
              tam: isFinite(tam) ? tam : 0,
            };
          } catch (e) {
            return null;
          }
        },
        idReal,
        tag,
        inicioSeg,
        String(filename || '')
      )
      .catch(() => null);
    const m = await limitar(leitura, 2500);
    return m === ESGOTOU ? null : m;
  };

  const amostrarMsg = async () => {
    if (lendoMsg || parar) return;
    lendoMsg = true;
    try {
      const m: any = await lerMsg();
      if (parar || !m) return;
      if (!m.achou) {
        msgAusente++;
        return;
      }
      msgAusente = 0;
      ackMsg = m.ack;
      estagio = m.estagio;
      if (m.id && !idReal) idReal = m.id;
      if (medidor && m.tam > 0) medidor.definirTamanho(m.tam);
    } catch (e) {
    } finally {
      lendoMsg = false;
    }
  };

  const esperarEnvio = async () => {
    const limite = Date.now() + esperaMs;
    while (Date.now() < limite && !parar) {
      if (ackMsg >= 1 || msgAusente >= 15) return;
      if (ackMsg < 0) throw new Error('O WhatsApp recusou o envio do arquivo');
      await new Promise((r) => setTimeout(r, 500));
    }
  };

  try {
    await page.evaluate(
      (id: string, tg: string) => {
        const inp = document.createElement('input');
        inp.type = 'file';
        inp.id = id;
        inp.style.display = 'none';
        document.body.appendChild(inp);
        const w: any = window as any;
        const ids: string[] = [];
        try {
          const store: any = w.WPP?.whatsapp?.MsgStore;
          const todas: any[] = store?.getModelsArray
            ? store.getModelsArray()
            : [];
          for (let i = todas.length - 1, n = 0; i >= 0 && n < 400; i--, n++) {
            const x: any = todas[i];
            if (x?.id?.fromMe && x.mediaData)
              ids.push(x.id?._serialized || String(x.id));
          }
        } catch (e) {}
        w.__lzSnap = w.__lzSnap || {};
        w.__lzSnap[tg] = ids;
      },
      inputId,
      tag
    );

    handle = await page.$('#' + inputId);
    if (!handle) throw new Error('Falha ao criar input de upload no navegador');
    await handle.uploadFile(filePath);

    if (medidor) {
      timerTick = setInterval(() => {
        try {
          if (!parar) medidor.atualizar(estagio, idReal);
        } catch (e) {}
      }, 250);
    }
    if (medidor || esperaMs) {
      timerMsg = setInterval(() => {
        amostrarMsg().catch(() => undefined);
      }, 500);
    }

    const response = await page.evaluate(
      async (
        id: string,
        chatId: string,
        fname: string,
        cap: string,
        tipo: string
      ) => {
        const W: any = (window as any).WPP;
        if (!W?.chat?.sendFileMessage)
          throw new Error('WPP.chat.sendFileMessage indisponível');
        const inp = document.getElementById(id) as HTMLInputElement | null;
        const file = inp?.files?.[0];
        if (!file) throw new Error('Arquivo não carregado no navegador');
        const opts: any = {
          type: tipo || 'auto',
          filename: fname || file.name,
          waitForAck: false,
        };
        if (cap) opts.caption = cap;
        return await W.chat.sendFileMessage(chatId, file, opts);
      },
      inputId,
      String(phone),
      String(filename || ''),
      String(caption || ''),
      String(type || 'auto')
    );
    try {
      const i: any = (response as any)?.id;
      const idResp = typeof i === 'string' ? i : String(i?._serialized || '');
      if (idResp) idReal = idResp;
    } catch (e) {}
    if (esperaMs) await esperarEnvio();
    return res.status(200).json({ status: 'success', response });
  } catch (error: any) {
    req.logger.error(
      '[send-local-file] ' +
        String(phone) +
        ' (' +
        String(filename || filePath) +
        '): ' +
        String(error?.message || error)
    );
    return res.status(500).json({
      status: 'error',
      message: error?.message || String(error),
      error: String(error),
    });
  } finally {
    parar = true;
    if (timerTick) clearInterval(timerTick);
    if (timerMsg) clearInterval(timerMsg);
    try {
      if (handle) await handle.dispose();
    } catch (e) {}
    try {
      await page.evaluate(
        (id: string, tg: string) => {
          const el = document.getElementById(id);
          if (el) el.remove();
          const w: any = window as any;
          if (w.__lzUp) delete w.__lzUp[tg];
          if (w.__lzSnap) delete w.__lzSnap[tg];
        },
        inputId,
        tag
      );
    } catch (e) {}
  }
}

function lzExtDe(nome: string, mime: string): string {
  const m = /\.([A-Za-z0-9]{1,8})$/.exec(nome || '');
  if (m) return m[1].toLowerCase();
  const mapa: any = {
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
    'image/gif': 'gif',
    'video/mp4': 'mp4',
    'audio/ogg': 'ogg',
    'audio/mpeg': 'mp3',
    'audio/mp4': 'm4a',
    'application/pdf': 'pdf',
    'application/zip': 'zip',
  };
  const base = String(mime || '')
    .split(';')[0]
    .trim()
    .toLowerCase();
  if (mapa[base]) return mapa[base];
  const p = base.split('/');
  return p.length === 2 && /^[a-z0-9]{1,5}$/.test(p[1]) ? p[1] : 'bin';
}

export async function downloadMediaFile(req: Request, res: Response) {
  const {
    messageId,
    dir,
    base,
    progressUrl = '',
    progressTag = '',
  } = req.body || {};
  if (!messageId || !dir || !base) {
    return res.status(400).json({
      status: 'error',
      message: 'Parameters messageId, dir and base are required',
    });
  }
  const page = (req.client as any)?.page;
  if (!page) {
    return res.status(500).json({
      status: 'error',
      message: 'Página do WhatsApp Web indisponível',
    });
  }
  const pasta = String(dir);
  const nomeBase = String(base)
    .replace(/[^A-Za-z0-9_-]/g, '')
    .slice(0, 80);
  if (!nomeBase || !path.isAbsolute(pasta) || !fs.existsSync(pasta)) {
    return res
      .status(400)
      .json({ status: 'error', message: 'Pasta de destino inválida' });
  }
  const tmp = path.join(pasta, nomeBase + '.' + Date.now() + '.part');
  let reqHttp: any = null;
  let ws: any = null;
  try {
    const info: any = await page.evaluate(async (id: string) => {
      const W: any = (window as any).WPP;
      let m: any = null;
      try {
        m = W.whatsapp?.MsgStore?.get?.(id);
      } catch (e) {}
      if (!m) {
        try {
          m = await W.chat.getMessageById(id);
        } catch (e) {}
      }
      if (!m) return null;
      const b64 = (v: any): string => {
        if (!v) return '';
        if (typeof v === 'string') return v;
        try {
          const u8 = v instanceof Uint8Array ? v : new Uint8Array(v);
          let s = '';
          for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
          return btoa(s);
        } catch (e) {
          return '';
        }
      };
      return {
        tipo: String(m.type || ''),
        mime: String(m.mimetype || ''),
        nome: String(m.filename || ''),
        chave: b64(m.mediaKey),
        caminho: String(m.directPath || ''),
        url: String(m.clientUrl || m.deprecatedMms3Url || ''),
      };
    }, String(messageId));

    let alvo = '';
    try {
      const u = new URL(String(info?.url || ''));
      if (u.protocol === 'https:' && /\.whatsapp\.net$/i.test(u.hostname))
        alvo = u.toString();
    } catch (e) {}
    if (!alvo && info?.caminho && String(info.caminho).startsWith('/'))
      alvo = 'https://mmg.whatsapp.net' + info.caminho;
    if (!info || !info.chave || !alvo) {
      return res.status(409).json({
        status: 'error',
        code: 'sem-campos',
        message: 'Mensagem sem dados de mídia para baixar direto',
      });
    }

    const t = info.tipo;
    const nomeChave =
      t === 'image' || t === 'sticker'
        ? 'Image'
        : t === 'video' || t === 'gif'
        ? 'Video'
        : t === 'audio' || t === 'ptt'
        ? 'Audio'
        : 'Document';
    const exp = Buffer.from(
      crypto.hkdfSync(
        'sha256',
        Buffer.from(info.chave, 'base64'),
        Buffer.alloc(32),
        'WhatsApp ' + nomeChave + ' Keys',
        112
      )
    );
    const iv = exp.subarray(0, 16);
    const decipher = crypto.createDecipheriv(
      'aes-256-cbc',
      exp.subarray(16, 48),
      iv
    );
    const mac = crypto.createHmac('sha256', exp.subarray(48, 80));
    mac.update(iv);

    let recebidos = 0;
    let total = 0;
    let ultimoEnvio = 0;
    let ultimoPct = -1;
    let cauda: Buffer = Buffer.alloc(0);
    const avisar = () => {
      if (!total) return;
      const agora = Date.now();
      const pct = Math.min(99, Math.floor((recebidos * 100) / total));
      if (pct > ultimoPct && agora - ultimoEnvio >= 1000) {
        ultimoPct = pct;
        ultimoEnvio = agora;
        lzProgresso(progressUrl, progressTag, pct, 'baixando');
      }
    };
    const dec = new Transform({
      transform(chunk: Buffer, _enc: any, cb: any) {
        try {
          recebidos += chunk.length;
          const buf = cauda.length ? Buffer.concat([cauda, chunk]) : chunk;
          if (buf.length <= 10) {
            cauda = Buffer.from(buf);
            return cb();
          }
          const util = buf.subarray(0, buf.length - 10);
          cauda = Buffer.from(buf.subarray(buf.length - 10));
          mac.update(util);
          const claro = decipher.update(util);
          avisar();
          cb(null, claro);
        } catch (e) {
          cb(e);
        }
      },
      flush(cb: any) {
        try {
          if (cauda.length !== 10)
            throw new Error('Arquivo incompleto recebido do WhatsApp');
          if (!mac.digest().subarray(0, 10).equals(cauda))
            throw new Error('Falha na verificação de integridade do arquivo');
          cb(null, decipher.final());
        } catch (e) {
          cb(e);
        }
      },
    });

    await new Promise<void>((resolve, reject) => {
      reqHttp = https.get(alvo, { timeout: 60000 }, (resp: any) => {
        if (resp.statusCode !== 200) {
          resp.resume();
          const er: any = new Error(
            'O WhatsApp respondeu ' + resp.statusCode + ' ao baixar a mídia'
          );
          er.http = resp.statusCode;
          return reject(er);
        }
        total = Number(resp.headers['content-length'] || 0);
        ws = fs.createWriteStream(tmp);
        pipeline(resp, dec, ws, (err: any) => (err ? reject(err) : resolve()));
      });
      reqHttp.on('timeout', () => {
        reqHttp.destroy(new Error('Tempo esgotado ao baixar do WhatsApp'));
      });
      reqHttp.on('error', reject);
    });

    const ext = lzExtDe(info.nome, info.mime);
    let destino = path.join(pasta, nomeBase + '.' + ext);
    for (let i = 1; fs.existsSync(destino) && i < 100; i++)
      destino = path.join(pasta, nomeBase + '_' + i + '.' + ext);
    fs.renameSync(tmp, destino);
    return res.status(200).json({
      status: 'success',
      response: {
        path: destino,
        bytes: fs.statSync(destino).size,
        mimetype: info.mime,
      },
    });
  } catch (error: any) {
    const http = error?.http;
    if (http === 404 || http === 410) {
      return res.status(410).json({
        status: 'error',
        code: 'expirada',
        message: 'A mídia não está mais disponível no WhatsApp',
      });
    }
    req.logger.error(
      '[download-media-file] ' +
        String(messageId) +
        ': ' +
        String(error?.message || error)
    );
    return res.status(500).json({
      status: 'error',
      message: error?.message || String(error),
      error: String(error),
    });
  } finally {
    try {
      if (reqHttp) reqHttp.destroy();
    } catch (e) {}
    if (ws) {
      try {
        if (!ws.destroyed) ws.destroy();
      } catch (e) {}
      await new Promise((r) => setTimeout(r, 200));
    }
    try {
      if (fs.existsSync(tmp)) fs.unlinkSync(tmp);
    } catch (e) {}
  }
}

export async function callState(req: Request, res: Response) {
  return lzChamada(req, res, 'state');
}
export async function callOffer(req: Request, res: Response) {
  return lzChamada(req, res, 'offer');
}
export async function callAccept(req: Request, res: Response) {
  return lzChamada(req, res, 'accept');
}
export async function callEnd(req: Request, res: Response) {
  return lzChamada(req, res, 'end');
}
export async function callMute(req: Request, res: Response) {
  return lzChamada(req, res, 'mute');
}

export const LZ_BLOCKLIST_VER = 'lzBlocklistV3';

function lzBlocklistContactId(phone: unknown): string | null {
  const digits = String(phone ?? '')
    .split('@')[0]
    .replace(/\D/g, '');
  if (digits.length < 8 || digits.length > 15) return null;
  return `${digits}@c.us`;
}

export async function getBlockListLz(req: Request, res: Response) {
  try {
    const response = await req.client.getBlockList();
    if (!Array.isArray(response)) throw new Error('Lista de bloqueio inválida');
    const blocked = response.map((contact: any) => ({
      phone: String(contact || '').split('@')[0],
    }));
    return res.status(200).json({ status: 'success', response: blocked });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: 'Error retrieving blocked contact list',
      error: String(error),
    });
  }
}

async function lzChangeBlocklist(req: Request, res: Response, block: boolean) {
  const contactId = lzBlocklistContactId(req.body?.phone);
  if (!contactId) {
    return res.status(400).json({
      status: 'error',
      message: 'A valid contact phone number is required',
    });
  }
  try {
    if (block) {
      // New WhatsApp Web chats can be keyed by LID. Blocking the PN version
      // fails with "pn contact ... without a chat" even when that LID chat exists.
      let targetId = String(req.body?.id || '');
      if (!/^\d+@lid$/.test(targetId)) {
        targetId = '';
        const page = (req.client as any)?.page;
        if (page) {
          targetId = await page.evaluate(async (phone: string) => {
            const W: any = (window as any).WPP;
            const entry = await W?.contact?.getPnLidEntry?.(phone);
            return String(entry?.lid?._serialized || '');
          }, contactId);
        }
      }
      const idToBlock = /^\d+@lid$/.test(targetId) ? targetId : contactId;
      req.logger.info(
        `[blocklist] blocking ${contactId} using chat identity ${idToBlock}`
      );
      await req.client.blockContact(idToBlock);
    } else await req.client.unblockContact(contactId);
    return res.status(200).json({
      status: 'success',
      response: { message: block ? 'Contact blocked' : 'Contact unblocked' },
    });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: block ? 'Error on block contact' : 'Error on unblock contact',
      error: String(error),
    });
  }
}

export async function blockContactLz(req: Request, res: Response) {
  return lzChangeBlocklist(req, res, true);
}

export async function unblockContactLz(req: Request, res: Response) {
  return lzChangeBlocklist(req, res, false);
}

export async function getChatsLastMessagesLz(req: Request, res: Response) {
  const page = (req.client as any)?.page;
  if (!page) {
    return res.status(500).json({
      status: 'error',
      message: 'Página do WhatsApp Web indisponível',
    });
  }
  try {
    const response = await page.evaluate(async () => {
      const W: any = (window as any).WPP;
      const out: any[] = [];
      if (!W?.chat) return out;
      const chats = (await W.chat.list({ count: 200 })) || [];
      for (const chat of chats) {
        const id = chat?.id?._serialized || chat?.id;
        if (!id) continue;
        let message: any = null;
        try {
          message =
            typeof chat?.getPreviewMessage === 'function'
              ? chat.getPreviewMessage()
              : chat?.previewMessage;
        } catch (e) {}
        if (!message) {
          try {
            message = chat?.msgs?.last?.();
          } catch (e) {}
        }
        if (!message) continue;
        out.push({
          id: String(id),
          body: String(message.body || ''),
          caption: String(message.caption || ''),
          type: String(message.type || ''),
          mimetype: String(message.mimetype || ''),
          fromMe: !!message.id?.fromMe,
          ack: message.ack ?? null,
          duration: Number(message.duration || 0),
          sender: String(
            message.id?.fromMe
              ? ''
              : message.notifyName ||
                  message.senderObj?.pushname ||
                  message.senderObj?.formattedName ||
                  message.senderObj?.name ||
                  ''
          ),
          senderId: String(
            message.id?.fromMe
              ? ''
              : message.author?._serialized || message.author || ''
          ),
        });
      }
      return out;
    });
    return res.status(200).json({ status: 'success', response });
  } catch (error) {
    req.logger.error(error);
    return res.status(500).json({
      status: 'error',
      message: 'Error on get chats last messages',
      error: String(error),
    });
  }
}
