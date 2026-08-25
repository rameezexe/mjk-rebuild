/** The authenticated caller, as far as authorisation cares: who and what role. */
export interface Actor {
  id: string;
  role: string;
}
