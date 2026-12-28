import type { MessagesService } from './messages.service.js';

export function runCleanExpiredMessagesJob(messagesService: MessagesService): Promise<void> {
  return messagesService.cleanExpiredMessages();
}
