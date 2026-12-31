export interface TabAI {
  readonly ready: boolean;
  start(): void;
  put(prompt: string): Promise<{ text: string; by: string }>;
  over(good: boolean): void;
}
export function tabAI(options: { /** The gateway's page. */ address: string; /** Where its frame stands. */ home: HTMLElement; height?: number }): TabAI;
