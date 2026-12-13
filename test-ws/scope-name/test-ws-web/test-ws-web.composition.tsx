import { MockProvider } from '@acme/acme.testing.mock-provider';
import { TestWsWeb } from "./test-ws-web.js";
    
export const TestWsWebBasic = () => {
  return (
    <MockProvider noTheme>
      <TestWsWeb />
    </MockProvider>
  );
}
