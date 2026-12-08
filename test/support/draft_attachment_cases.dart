const _originalDoodle = {
  'type': 'doodle',
  'path': 'original.png',
};
const baseAttachment = {
  ..._originalDoodle,
  'name': 'Original',
};
const localAttachmentEdit = {
  ..._originalDoodle,
  'name': 'Local edit',
};
const remoteAttachmentEdit = {
  ..._originalDoodle,
  'name': 'Remote edit',
};
const localAttachmentAdd = {
  'type': 'doodle',
  'path': 'local.png',
  'name': 'Local addition',
};
const remoteAttachmentAdd = {
  'type': 'doodle',
  'url': 'https://example.test/legacy.png',
  'name': 'Remote addition',
};

const draftAttachmentCases = [
  (
    name: 'competing edits',
    base: [baseAttachment],
    local: [localAttachmentEdit],
    remote: [remoteAttachmentEdit],
    merged: null,
  ),
  (
    name: 'local edit and remote removal',
    base: [baseAttachment],
    local: [localAttachmentEdit],
    remote: <Map<String, String>>[],
    merged: null,
  ),
  (
    name: 'local removal and remote edit',
    base: [baseAttachment],
    local: <Map<String, String>>[],
    remote: [remoteAttachmentEdit],
    merged: null,
  ),
  (
    name: 'independent additions',
    base: <Map<String, String>>[],
    local: [localAttachmentAdd],
    remote: [remoteAttachmentAdd],
    merged: [remoteAttachmentAdd, localAttachmentAdd],
  ),
  (
    name: 'remote-only edit',
    base: [baseAttachment],
    local: [baseAttachment],
    remote: [remoteAttachmentEdit],
    merged: [remoteAttachmentEdit],
  ),
];
