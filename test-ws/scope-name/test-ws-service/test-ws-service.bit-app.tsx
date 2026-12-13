import { NodeServer } from '@bitdev/node.node-server';

export default NodeServer.from({
  name: 'test-ws-service',
  mainPath: './test-ws-service.app-root.js',
});
