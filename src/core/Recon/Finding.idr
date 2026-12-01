-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| The finding wire type, reference version (ADR 0003; ultraplan §4.4).
|||
||| R-8 (first half): a finding's evidence class is a function of the tier of
||| the check that produced it, and a rule cannot set it. The record's
||| constructor is not exported, so outside this module the only way to make
||| a finding is `mkFinding`, which derives the class from the tier. The
||| second half of R-8 (the type round-trips through I-JSON/JCS) is open.
module Recon.Finding

%default total

||| What kind of check produced a finding.
public export
data Tier
  = ||| The filesystem or git is the ground truth (a link target exists).
    Ground
  | ||| A declared protocol between two surfaces (an ABI/FFI bijection).
    Protocol
  | ||| An inference with no declared slot (a spelling policy guessed).
    Inferred
  | ||| Anything a language model suggested.
    Suggested

||| The evidence class, as pons-asinorum names them.
public export
data EvidenceClass = DATAFLOW | PROTOCOL | HEURISTIC | SPECULATIVE

public export
Eq EvidenceClass where
  DATAFLOW == DATAFLOW = True
  PROTOCOL == PROTOCOL = True
  HEURISTIC == HEURISTIC = True
  SPECULATIVE == SPECULATIVE = True
  _ == _ = False

||| The only map from tier to evidence class.
public export
evidenceClass : Tier -> EvidenceClass
evidenceClass Ground = DATAFLOW
evidenceClass Protocol = PROTOCOL
evidenceClass Inferred = HEURISTIC
evidenceClass Suggested = SPECULATIVE

||| A finding. `export`, not `public export`: the constructor is private, so
||| no rule outside this module can choose `evidence`.
export
record Finding where
  constructor MkFinding
  ruleId   : String
  tier     : Tier
  evidence : EvidenceClass
  message  : String

||| The one way to make a finding outside this module.
export
mkFinding : (ruleId : String) -> Tier -> (message : String) -> Finding
mkFinding r t m = MkFinding r t (evidenceClass t) m

export
findingRule : Finding -> String
findingRule = ruleId

export
findingTier : Finding -> Tier
findingTier = tier

export
findingEvidence : Finding -> EvidenceClass
findingEvidence = evidence

export
findingMessage : Finding -> String
findingMessage = message

||| R-8: the class of any finding made by `mkFinding` is its tier's class.
export
evidenceIsDerived : (r : String) -> (t : Tier) -> (m : String) ->
                    findingEvidence (mkFinding r t m) = evidenceClass t
evidenceIsDerived r t m = Refl

||| A finding can gate (fail a check) unless it is speculative.
export
canGate : Finding -> Bool
canGate f = not (findingEvidence f == SPECULATIVE)

||| Nothing a language model suggested can gate.
export
suggestedCannotGate : (r : String) -> (m : String) ->
                      canGate (mkFinding r Suggested m) = False
suggestedCannotGate r m = Refl

||| Every other tier can.
export
groundCanGate : (r : String) -> (m : String) -> canGate (mkFinding r Ground m) = True
groundCanGate r m = Refl
