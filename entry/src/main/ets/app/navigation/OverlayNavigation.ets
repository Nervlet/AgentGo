export type Overlay = '' | 'tasks' | 'new-task' | 'project' | 'voice';

export interface OverlayNavigation {
  active: Overlay;
  parents: Overlay[];
}

// Keep the caller underneath a form. Revisiting an ancestor removes its children.
export function openOverlayRoute(current: OverlayNavigation, target: Overlay,
  replaceCurrent: boolean = false): OverlayNavigation {
  if (target === '') return { active: '', parents: [] };
  const path: Overlay[] = current.active === '' ? [] : current.parents.concat([current.active]);
  const existing = path.indexOf(target);
  if (existing >= 0) return { active: target, parents: path.slice(0, existing) };
  return { active: target, parents: replaceCurrent ? path.slice(0, -1) : path };
}

export function closeOverlayRoute(current: OverlayNavigation): OverlayNavigation {
  if (current.parents.length === 0) return { active: '', parents: [] };
  return { active: current.parents[current.parents.length - 1], parents: current.parents.slice(0, -1) };
}
