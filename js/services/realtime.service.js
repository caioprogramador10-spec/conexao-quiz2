/**
 * Sincronização de sala em tempo real com reconexão.
 *
 * Estratégia: qualquer evento (mudança em rooms/participants/answers) apenas
 * DISPARA uma releitura de get_room_state — o servidor é a fonte da verdade.
 * Isso elimina inconsistências entre participantes e torna a reconexão trivial:
 * ao reconectar (ou voltar à aba), basta reler o estado.
 */
import { supabase } from './supabase.js';
import { getRoomState } from './game.service.js';

export class RoomSync {
  /**
   * @param {string} roomId
   * @param {{onState:(s)=>void, onError?:(e)=>void, onConnection?:(ok:boolean)=>void,
   *          onAnswer?:()=>void, onParticipants?:()=>void, presence?:{key:string, name:string}}} handlers
   */
  constructor(roomId, handlers) {
    this.roomId = roomId;
    this.h = handlers;
    this.channel = null;
    this.presenceChannel = null;
    this.clockOffset = 0; // servidor - cliente (ms)
    this.state = null;
    this._pending = null;
    this._again = false;
    this._poll = null;
    this._destroyed = false;
    this._onVisible = () => document.visibilityState === 'visible' && this.refresh();
    this._onOnline = () => { this.h.onConnection?.(true); this.resubscribe(); };
    this._onOffline = () => this.h.onConnection?.(false);
  }

  /** Agora no relógio do servidor (ms) */
  now() { return Date.now() + this.clockOffset; }

  async start() {
    await this.refresh();
    this.subscribe();
    document.addEventListener('visibilitychange', this._onVisible);
    window.addEventListener('online', this._onOnline);
    window.addEventListener('offline', this._onOffline);
    // Rede de segurança: ressincroniza periodicamente mesmo sem eventos
    this._poll = setInterval(() => this.refresh(), 8000);
  }

  subscribe() {
    const id = this.roomId;
    this.channel = supabase
      .channel(`room-db-${id}-${Math.random().toString(36).slice(2, 8)}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'rooms', filter: `id=eq.${id}` }, () => this.refresh())
      .on('postgres_changes', { event: '*', schema: 'public', table: 'participants', filter: `room_id=eq.${id}` }, () => {
        this.h.onParticipants?.();
        this.refresh();
      })
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'answers', filter: `room_id=eq.${id}` }, () => {
        this.h.onAnswer?.();
        this.refresh();
      })
      .subscribe((status) => {
        if (status === 'SUBSCRIBED') { this.h.onConnection?.(true); this.refresh(); }
        if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') {
          this.h.onConnection?.(false);
          setTimeout(() => !this._destroyed && this.resubscribe(), 2500);
        }
      });

    if (this.h.presence) {
      this.presenceChannel = supabase.channel(`room-presence-${id}`, { config: { presence: { key: this.h.presence.key } } });
      this.presenceChannel
        .on('presence', { event: 'sync' }, () => this.h.onPresence?.(this.presenceChannel.presenceState()))
        .subscribe(async (status) => {
          if (status === 'SUBSCRIBED') await this.presenceChannel.track({ name: this.h.presence.name, at: Date.now() });
        });
    } else if (this.h.onPresence) {
      this.presenceChannel = supabase.channel(`room-presence-${id}`);
      this.presenceChannel
        .on('presence', { event: 'sync' }, () => this.h.onPresence(this.presenceChannel.presenceState()))
        .subscribe();
    }
  }

  async resubscribe() {
    if (this._destroyed) return;
    await this.unsubscribe();
    this.subscribe();
    this.refresh();
  }

  async unsubscribe() {
    if (this.channel) await supabase.removeChannel(this.channel);
    if (this.presenceChannel) await supabase.removeChannel(this.presenceChannel);
    this.channel = this.presenceChannel = null;
  }

  /** Relê o estado (coalescendo chamadas concorrentes) */
  async refresh() {
    if (this._destroyed) return;
    if (this._pending) { this._again = true; return this._pending; }
    this._pending = (async () => {
      try {
        const t0 = Date.now();
        const s = await getRoomState(this.roomId);
        const t1 = Date.now();
        // Estima a diferença de relógio usando o ponto médio da requisição
        const serverNow = new Date(s.server_now).getTime();
        this.clockOffset = serverNow - (t0 + t1) / 2;
        this.state = s;
        this.h.onConnection?.(true);
        this.h.onState(s);
      } catch (e) {
        this.h.onError?.(e);
      } finally {
        this._pending = null;
        if (this._again) { this._again = false; this.refresh(); }
      }
    })();
    return this._pending;
  }

  async destroy() {
    this._destroyed = true;
    clearInterval(this._poll);
    document.removeEventListener('visibilitychange', this._onVisible);
    window.removeEventListener('online', this._onOnline);
    window.removeEventListener('offline', this._onOffline);
    await this.unsubscribe();
  }
}
