import type { IceServerEntry, IceServersResult, TurnPort } from '../ports/turn.port.js';

const DEFAULT_STUN_SERVERS = [
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
];

export class CloudflareTurnAdapter implements TurnPort {
  constructor(
    private readonly keyId?: string,
    private readonly apiToken?: string,
  ) {}

  async getIceServers(): Promise<IceServersResult> {
    if (this.keyId && this.apiToken) {
      try {
        const res = await fetch(
          `https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(this.keyId)}/credentials/generate-ice-servers`,
          {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${this.apiToken}`,
              'Content-Type': 'application/json',
            },
            body: JSON.stringify({ ttl: 3600 }),
          },
        );
        if (res.ok) {
          const data = (await res.json()) as { iceServers?: IceServerEntry[] };
          if (Array.isArray(data.iceServers) && data.iceServers.length > 0) {
            return {
              iceServers: data.iceServers,
              turnEnabled: true,
            };
          }
        }
      } catch (err) {
        console.warn('Cloudflare Realtime TURN fetch failed', err);
      }
    }

    return {
      iceServers: [{ urls: DEFAULT_STUN_SERVERS }],
      turnEnabled: false,
    };
  }
}
