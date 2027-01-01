self.addEventListener('push', function (event) {
  let payload = {};
  try {
    payload = event.data ? event.data.json() : {};
  } catch (_) {
    payload = { title: 'Flexiyo', body: event.data ? event.data.text() : 'You have a new message' };
  }

  const title = typeof payload.title === 'string' && payload.title.length > 0 ? payload.title : 'Flexiyo';
  const body = typeof payload.body === 'string' && payload.body.length > 0 ? payload.body : 'You have a new message';
  const data = payload.data && typeof payload.data === 'object' ? payload.data : {};
  const tag = typeof payload.tag === 'string' && payload.tag.length > 0 ? payload.tag : undefined;

  const callDismissTypes = ['call_decline', 'call_end', 'call_answer'];
  if (callDismissTypes.indexOf(data.type) !== -1 && typeof data.callId === 'string') {
    const targetTag = 'call:' + data.callId;
    event.waitUntil(
      self.registration.getNotifications({ tag: targetTag }).then(function (list) {
        list.forEach(function (n) { n.close(); });
      }),
    );
    return;
  }

  if (data.type === 'call_cancel' && typeof data.callId === 'string') {
    const caller = typeof data.callerUsername === 'string' ? data.callerUsername : 'Someone';
    const isVideo = data.callType === 'video';
    const avatarIcon =
      typeof data.callerAvatarUrl === 'string' && data.callerAvatarUrl.length > 0
        ? data.callerAvatarUrl
        : '/icons/Icon-192.png';
    event.waitUntil(
      self.registration.showNotification(isVideo ? 'Missed video call' : 'Missed audio call', {
        body: caller,
        icon: avatarIcon,
        badge: '/icons/Icon-192.png',
        tag: 'call:' + data.callId,
        requireInteraction: true,
        actions: [
          { action: 'open_chat', title: 'Message' },
          { action: 'callback', title: 'Call back' },
        ],
        data: data,
      }),
    );
    return;
  }

  if (data.type === 'call_invite' && typeof data.callId === 'string') {
    const caller = typeof data.callerUsername === 'string' ? data.callerUsername : 'Someone';
    const isVideo = data.callType === 'video';
    const avatarIcon =
      typeof data.callerAvatarUrl === 'string' && data.callerAvatarUrl.length > 0
        ? data.callerAvatarUrl
        : '/icons/Icon-192.png';
    event.waitUntil(
      self.registration.showNotification(isVideo ? 'Incoming video call' : 'Incoming call', {
        body: caller,
        icon: avatarIcon,
        badge: '/icons/Icon-192.png',
        tag: 'call:' + data.callId,
        requireInteraction: true,
        actions: [
          { action: 'decline', title: 'Decline' },
          { action: 'answer', title: 'Answer' },
        ],
        data: data,
      }),
    );
    return;
  }

  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (clients) {
      const chatId = typeof data.chatId === 'string' ? data.chatId : '';
      const hasVisibleSameChat = clients.some(function (client) {
        if (client.visibilityState !== 'visible') return false;
        if (!chatId) return true;
        return client.url.indexOf('/c/' + chatId) !== -1;
      });
      if (hasVisibleSameChat) return;

      return self.registration.showNotification(title, {
        body: body,
        icon: '/icons/Icon-192.png',
        badge: '/icons/Icon-192.png',
        tag: tag,
        data: data,
      });
    }),
  );
});

self.addEventListener('notificationclick', function (event) {
  event.notification.close();
  const data = Object.assign({}, event.notification.data || {});
  if (event.action) {
    data.callAction = event.action;
  }
  const targetPath =
    typeof data.chatId === 'string' && data.chatId.length > 0
      ? '/c/' + encodeURIComponent(data.chatId)
      : data.type === 'message_request'
        ? '/inbox/requests'
        : data.type === 'follow_request'
          ? '/follow-requests'
          : '/inbox';

  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (clients) {
      for (const client of clients) {
        if ('focus' in client) {
          client.focus();
          client.postMessage({ type: 'open_notification', path: targetPath, data: data });
          return;
        }
      }
      if (self.clients.openWindow) {
        return self.clients.openWindow(targetPath);
      }
    }),
  );
});
