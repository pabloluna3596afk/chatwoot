import CopilotMessagesAPI from 'dashboard/api/captain/copilotMessages';
import { createStore, generateMutationTypes } from '../storeFactory';

const mutationTypes = generateMutationTypes('CopilotMessages');

const upsertMessage = (state, data) => {
  const index = state.records.findIndex(record => record.id === data.id);
  if (index === -1) state.records.push(data);
  else if ((data.updated_at || 0) >= (state.records[index].updated_at || 0))
    state.records[index] = data;
};

export default createStore({
  name: 'CopilotMessages',
  API: CopilotMessagesAPI,
  getters: {
    getMessagesByThreadId:
      (state, getters, rootState, rootGetters) => copilotThreadId => {
        return state.records
          .filter(
            record =>
              record.copilot_thread?.id === Number(copilotThreadId) &&
              record.account_id === Number(rootGetters.getCurrentAccountId)
          )
          .sort((a, b) => a.id - b.id);
      },
  },
  mutations: {
    [mutationTypes.UPSERT]: upsertMessage,
    [mutationTypes.SET](state, records) {
      records.forEach(record => upsertMessage(state, record));
    },
  },
  actions: () => ({
    upsert({ commit }, data) {
      commit(mutationTypes.UPSERT, data);
    },
  }),
});
