/* global axios */
import ApiClient from '../ApiClient';

class CopilotThreads extends ApiClient {
  stop(id) {
    return axios.post(`${this.url}/${id}/stop`);
  }

  constructor() {
    super('captain/copilot_threads', { accountScoped: true });
  }
}

export default new CopilotThreads();
