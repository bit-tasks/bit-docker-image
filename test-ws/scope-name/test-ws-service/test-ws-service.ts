import { mockAnnouncements } from "@org/scope-name.entities.announcement";

/**
 * corporate service
 */
export class TestWsService {
  /**
   * say hello.
   */
  async listAnnouncements() {
    return mockAnnouncements();
  }

  /**
   * create a new instance of a corporate service.
   */
  static from() {
    return new TestWsService();
  }
}    
