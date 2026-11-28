import { dispatchControlResult } from './model-api.ts';
import { dispatchController } from './public/model-boundary.mjs';

// Dispatch needs coordinates and physical observations. The provider payload
// may contain a complete conversation or tool contract.
function controlObservation(observation) {
  if (!observation.effect) return observation;
  const { kind, task_id, ticket, operation_id, card_id, backend } = observation.effect;
  return { ...observation, effect: { kind, task_id, ticket, operation_id, card_id, backend } };
}

export class DispatchControl {
  #control = dispatchController();

  step(observed) {
    return dispatchControlResult(this.#control('step', controlObservation(observed)));
  }
}
