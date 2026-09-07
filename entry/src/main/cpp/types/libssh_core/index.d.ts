export const backendStatus: () => string;

declare const sshCore: {
  backendStatus: typeof backendStatus;
};

export default sshCore;

