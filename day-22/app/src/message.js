// The text the app answers with. verify.sh edits this file to measure how fast a change shows up
// in the cluster: Skaffold and Tilt copy it into the running container, and node --watch restarts.
export const message = 'Hello from Day 22';
