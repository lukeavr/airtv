/** Calls to the TV's internal message system. */

interface Bridge {
  onservicecallback: (reply: string) => void;
  call(uri: string, params: string): void;
  cancel?(): void;
}

declare global {
  interface Window {
    PalmServiceBridge?: new () => Bridge;
    webOSSystem?: { activate?(): void };
    PalmSystem?: { activate?(): void };
  }
}

export const SERVICE = 'luna://app.airtv.tv.service';

// Kept here until they answer, because the TV drops a bridge that nothing refers to.
const bridges = new Set<Bridge>();

function open(uri: string, params: object, receive: (reply: any, bridge: Bridge) => void): void {
  if (!window.PalmServiceBridge) {
    receive({ returnValue: false, errorCode: 'NO_BRIDGE' }, undefined as unknown as Bridge);
    return;
  }
  const bridge = new window.PalmServiceBridge();
  bridges.add(bridge);
  bridge.onservicecallback = (text) => {
    let reply;
    try {
      reply = JSON.parse(text);
    } catch {
      reply = { returnValue: false, errorCode: 'BAD_REPLY' };
    }
    receive(reply, bridge);
  };
  bridge.call(uri, JSON.stringify(params));
}

/** One question, one answer. Check `returnValue` in the reply. */
export function call(uri: string, params: object = {}): Promise<any> {
  return new Promise((resolve) => {
    open(uri, params, (reply, bridge) => {
      bridges.delete(bridge);
      resolve(reply);
    });
  });
}

/** Calls `receive` for each reply until the app closes. */
export function subscribe(uri: string, receive: (reply: any) => void): void {
  open(uri, { subscribe: true }, receive);
}
