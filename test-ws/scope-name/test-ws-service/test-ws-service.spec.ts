import { TestWsService } from './test-ws-service.js';

describe('corporate service', () => {
  it('should say hello', async () => {
    const testWsService = TestWsService.from();
    const announcements = await testWsService.listAnnouncements();
    expect(announcements.length).toEqual(2);
  })
});
