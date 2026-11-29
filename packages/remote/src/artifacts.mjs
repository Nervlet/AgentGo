export const ARTIFACT_ENTRY = 'agentgo.artifact';
export const ARTIFACT_SCAN_LIMIT = 64;
const MAX_IMAGES = 16;
const MAX_PRESENTATIONS = 4;
const detailPattern = /^[A-Za-z0-9_-]{1,100}:\d{1,4}$/;
const imageMime = /^image\/(png|jpeg|gif|webp)$/;

export const ARTIFACT_INSTRUCTIONS = 'Tool images stay in Execution unless explicitly delivered. In Codemode, use list_tool_artifacts to get stable IDs ' +
  'for images already returned by tools in the current turn. Call present_artifact with the exact ID and a short caption when the user needs the image. ' +
  'Use mode "action" for an authorized action such as scanning a sign-in QR code; that card appears immediately. Use "result" for a delivered image. ' +
  'If the image was just captured in a script, wait for that script to complete before listing it. Do not present inspection-only images, passwords, ' +
  'API keys, or unrelated private data. Tell the user to request a fresh code if it expires. Do not use paths or Markdown image references for delivery.';

export const artifactTools = [
  { name: 'list_tool_artifacts', label: 'List tool images', group: 'artifacts',
    description: 'List stable artifact IDs and originating tool names for images already returned by tools in the current user turn. Call after the image-producing script completes.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    outputSchema: { type: 'object', required: ['artifacts'], properties: { artifacts: { type: 'array', items: {
      type: 'object', required: ['artifactId', 'mimeType'], properties: { artifactId: { type: 'string' }, mimeType: { type: 'string' },
        toolName: { type: 'string' }, label: { type: 'string' } }
    } } } } },
  { name: 'present_artifact', label: 'Present image', group: 'artifacts',
    description: 'Show an existing image from the current turn in the conversation, using its exact artifact ID. Does not upload externally or read files or URLs.',
    parameters: { type: 'object', additionalProperties: false, required: ['artifactId', 'caption', 'mode'], properties: {
      artifactId: { type: 'string', maxLength: 512, description: 'Exact ID from list_tool_artifacts for the selected image. Never use a path or URL.' },
      caption: { type: 'string', minLength: 1, maxLength: 160, description: 'Short single-line description or instruction in the user’s language.' },
      mode: { type: 'string', enum: ['result', 'action'], description: 'Use action to show the image immediately for a user-authorized step; result shows it after the turn.' }
    } },
    outputSchema: { type: 'object', required: ['presented', 'artifactId', 'alreadyPresented'], properties: {
      presented: { type: 'boolean' }, artifactId: { type: 'string' }, alreadyPresented: { type: 'boolean' }
    } } }
];

export function validImageArtifact(record) {
  return !!record && typeof record.detailRef === 'string' && detailPattern.test(record.detailRef) &&
    typeof record.mimeType === 'string' && imageMime.test(record.mimeType) && ['result', 'action'].includes(record.mode) &&
    typeof record.caption === 'string' && !!record.caption.trim() && record.caption.length <= 160 && !/[\u0000-\u001f\u007f\u2028\u2029]/u.test(record.caption);
}

export function artifactImageBlock(record) {
  if (!validImageArtifact(record)) return undefined;
  return { type: 'image', detailRef: record.detailRef, mimeType: record.mimeType, text: record.caption, artifactMode: record.mode };
}

/** Only runtime-selected, committed tool images may be listed or delivered. No path lookup. */
export async function deliverArtifact(name, args, { images, presented, scope }, commit, cleanCaption = value => value) {
  const choices = [...new Map(images.filter(image => detailPattern.test(image.detailRef ?? '') && imageMime.test(image.mimeType ?? ''))
    .map(image => [image.detailRef, { ...image, artifactId: 'image:' + scope + ':' + image.detailRef }])).values()].slice(0, MAX_IMAGES);
  if (name === 'list_tool_artifacts') return { artifacts: choices.map(({ artifactId, mimeType, toolName, label }) => ({ artifactId, mimeType, toolName, label })) };
  if (name !== 'present_artifact') throw Error('Unknown artifact operation.');
  const source = choices.find(image => image.artifactId === args?.artifactId);
  if (!source) throw Error('That image is not available in the current turn. Use list_tool_artifacts for exact IDs.');
  const record = { detailRef: source.detailRef, mimeType: source.mimeType,
    caption: typeof args.caption === 'string' ? cleanCaption(args.caption).trim() : '', mode: args.mode };
  if (!validImageArtifact(record)) throw Error('Use a nonempty single-line caption of at most 160 characters and a valid presentation mode.');
  const repeat = presented.has(source.detailRef);
  if (!repeat) {
    if (presented.size >= MAX_PRESENTATIONS) throw Error('This turn already has four presented images.');
    await commit(record);
  }
  return { presented: true, artifactId: source.artifactId, alreadyPresented: repeat };
}
