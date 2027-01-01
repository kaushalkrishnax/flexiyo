export interface PushNotification {
  title: string;
  body: string;
  image?: string;
  data?: Record<string, string>;
  tag?: string;
}

export interface WebPushSubscription {
  endpoint: string;
  keys: {
    p256dh: string;
    auth: string;
  };
}

export interface FcmSendResult {
  outcome: 'accepted' | 'pruned' | 'auth_error' | 'transient' | 'rejected';
  status?: number;
  errorCode?: string;
  detail?: string;
}

export interface PushPort {
  isFcmConfigured(): boolean;
  isWebPushConfigured(): boolean;
  sendFcmNotification(tokens: string[], notification: PushNotification): Promise<Map<string, FcmSendResult>>;
  sendFcmData(tokens: string[], data: Record<string, string>): Promise<Map<string, FcmSendResult>>;
  sendWebPush(rawSubscription: string, notification: PushNotification): Promise<'accepted' | 'pruned' | 'failed'>;
  parseWebPushSubscription(raw: string): WebPushSubscription | null;
}
