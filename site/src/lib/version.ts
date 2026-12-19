const VERSION = /^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/;

export function compareVersions(left: string, right: string): number {
  const a = left.split('.').map(Number);
  const b = right.split('.').map(Number);
  for (let index = 0; index < 3; index += 1) {
    if (a[index] !== b[index]) return a[index] - b[index];
  }
  return 0;
}

// Deploys pass the newest public release; local and pull-request builds treat project.yml as shipped.
export function resolveReleasedVersion(released: string | undefined, project: string): string {
  if (!released) return project;
  if (!VERSION.test(released) || compareVersions(released, project) > 0) {
    throw new Error(`SITE_RELEASED_VERSION ${released} is not a released version at or below ${project}.`);
  }
  return released;
}
