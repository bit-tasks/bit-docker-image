import { Platform } from '@bitdev/platforms.platform';

const TestWsWeb = import.meta.resolve('@org/scope-name.test-ws-web');
const TestWsService = import.meta.resolve('@org/scope-name.test-ws-service');

export const TestWs = Platform.from({
  name: 'test-ws',

  frontends: {
    main: TestWsWeb,
    mainPortRange: [3000, 3100]
  },

  backends: {
    main: TestWsService,
  },
});

export default TestWs;
