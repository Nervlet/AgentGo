/** Shared checkout identities used by the UI controller and application commands. */
export interface GitBranchChoice { ref: string; name: string; remote: boolean; }
export interface GitBranchChoices { currentRef: string; head: string; branches: GitBranchChoice[]; }
export interface WorkspaceContext { directory: string; repositoryRoot: string; branch: string; }
