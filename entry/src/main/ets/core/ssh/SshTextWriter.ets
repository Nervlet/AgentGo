/** Ordered UTF-8 writes supplied by an SSH channel. */
export interface SshTextWriter { send(value: string): Promise<void>; }
