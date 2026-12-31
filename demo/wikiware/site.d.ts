import type { Options, Box } from './box.js';
import type { ownAccount } from './account.js';
export function startSite(options: Omit<Options, 'site' | 'ask' | 'account'> & {
  /** The function's own address. */ server: string;
  mark?: string; site?: string; back?: string; apart?: boolean;
  copilot?: { clientId: string };
  /** BLOOMWINNOW of account.js, for the choice to ask one's own subscriptions. */ gateway?: { title: string; window: string; icon: string; lead?: string; needs?: string } | null;
  /** The gateway's page for free AI in the visitor's browser (tab.js), such as BLOOMWINNOW.tab. */ tab?: string | null;
  /** The address of story.json, for the question marks that tell how each part came to be. */ story?: string | null;
  /** The page's own account, when it has one already. */ ai?: (ReturnType<typeof ownAccount> & { choose(typed: string): void; changed?: () => void }) | null;
  watch?: Record<string, unknown>;
  /** Called when the visitor's AI account changes. */ changed?: () => void;
}): Box & { own: ReturnType<typeof ownAccount>; /** Opens the window to pick an account. */ choose(): void };
