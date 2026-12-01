-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| Behaviour of the reference core (src/core/Recon) on concrete slots: one
||| line per case, exit 1 if any case fails. These cases are also the first
||| entries of the conformance corpus the Zig implementation must match
||| (ADR 0003). tests/core_check.sh builds and runs this.
module CoreCheck

import Recon.Core
import Recon.Finding
import Recon.Graph
import Data.Either
import Data.List
import Data.String
import Decidable.Equality
import Data.List.Quantifiers
import System

check : String -> Bool -> IO Bool
check name ok = do
  putStrLn ((if ok then "ok   " else "FAIL ") ++ name)
  pure ok

obs : String -> SurfaceId -> Hash -> Obs String
obs v s h = MkObs v s 0 (length v) h

-- Comparison map: case folding (stands in for NFC then case folding).
fold : String -> String
fold = toLower

kind : Outcome s -> String
kind Agree = "agree"
kind (Propose _) = "propose"
kind (Review _) = "review"

editsOf : Outcome s -> List SurfaceId
editsOf (Propose p) = map (.surface) p.edits
editsOf _ = []

patchValues : {0 s : Slot String k} -> Outcome s -> List String
patchValues (Propose p) = map value (patches p)
  where
    value : Patch String -> String
    value pt = pt.value
patchValues _ = []

applyWith : Outcome s -> (SurfaceId -> Maybe Hash) -> String
applyWith (Propose p) cur = case apply p cur of
  Right (ps, _) => "applied " ++ show (length ps)
  Left (Stale sf) => "refused stale " ++ sf
applyWith _ _ = "no proposal"

main : IO ()
main = do
  -- 1. All surfaces agree modulo case folding: nothing to do.
  let s1 = MkSlot "name" fold (Just "deed") [obs "Recon" "README.adoc" "h1", obs "recon" "deed" "h2"]
  c1 <- check "agree modulo the comparison map" (kind (classify s1) == "agree")

  -- 2. Disagreement, deed is the authority: propose README := deed's value.
  let s2 = MkSlot "name" fold (Just "deed")
             [obs "Recon-Silly" "README.adoc" "h1", obs "recon-silly-ation" "deed" "h2"]
  let o2 = classify s2
  c2 <- check "disagreement with authority proposes" (kind o2 == "propose")
  c3 <- check "only the disagreeing surface is edited" (editsOf o2 == ["README.adoc"])
  c4 <- check "the patch writes the authority's literal value" (patchValues o2 == ["recon-silly-ation"])

  -- 3. Folded agreement with the authority is not an edit; the literal
  --    case difference is reported, never rewritten (D152).
  let s3 = MkSlot "name" fold (Just "deed")
             [obs "RECON-SILLY-ATION" "README.adoc" "h1", obs "recon-silly-ation" "deed" "h2",
              obs "Recon" "CHANGELOG.md" "h3"]
  c5 <- check "a surface equal modulo the map is not edited" (editsOf (classify s3) == ["CHANGELOG.md"])

  -- 4. No authority declared: review, never a guess.
  let s4 = MkSlot "licence" id Nothing [obs "MPL-2.0" "LICENSE" "h1", obs "MIT" "README.adoc" "h2"]
  c6 <- check "no authority gives review" (kind (classify s4) == "review")

  -- 5. Authority declared but silent on this fact: review.
  let s5 = MkSlot "licence" id (Just "deed") [obs "MPL-2.0" "LICENSE" "h1", obs "MIT" "README.adoc" "h2"]
  c7 <- check "silent authority gives review" (kind (classify s5) == "review")

  -- 6. Authority contradicts itself: review.
  let s6 = MkSlot "licence" id (Just "deed")
             [obs "MPL-2.0" "deed" "h1", obs "MIT" "deed" "h1", obs "MIT" "README.adoc" "h2"]
  c8 <- check "self-contradicting authority gives review" (kind (classify s6) == "review")

  -- 7. Apply: fresh inputs apply; one changed surface refuses (R-6b).
  let fresh = \sf => lookup sf [("README.adoc", "h1"), ("deed", "h2")]
  let stale = \sf => lookup sf [("README.adoc", "h1-changed"), ("deed", "h2")]
  let gone  = \sf => lookup sf [("deed", "h2")]
  c9  <- check "apply with current hashes" (applyWith o2 fresh == "applied 1")
  c10 <- check "apply refuses a changed surface" (applyWith o2 stale == "refused stale README.adoc")
  c11 <- check "apply refuses a vanished surface" (applyWith o2 gone == "refused stale README.adoc")

  -- 8. R-8: evidence class comes from the tier.
  let f = mkFinding "dead-anchor" Ground "anchor #x is not defined"
  c12 <- check "ground finding is DATAFLOW and can gate" (findingEvidence f == DATAFLOW && canGate f)
  c13 <- check "suggested finding cannot gate" (not (canGate (mkFinding "style" Suggested "maybe")))

  -- 9. R-5 (a): constraints may not cross the per-file credit zone.
  let credA = MkNode "credit:README.adoc" (MkCls Credit PerFile)
  let credB = MkNode "credit:EXPLAINME.adoc" (MkCls Credit PerFile)
  let auth  = MkNode "authorship" (MkCls Authorship RepoWide)
  let name  = MkNode "name" (MkCls Identity RepoWide)
  c14 <- check "credit to credit is admitted" (isRight (mkEdge credA credB (AgreeModulo "nfc")))
  c15 <- check "credit to authorship is refused" (not (isRight (mkEdge credA auth Exists)))
  c16 <- check "authorship to credit is refused too (undirected)" (not (isRight (mkEdge auth credA Exists)))
  c17 <- check "edges outside the zone are admitted" (isRight (mkEdge name auth (AgreeModulo "casefold")))

  -- 10. R-5 (b): a credit merge validates only with its provenance.
  let src = Just (["git-log:README.adoc"], "same holder, same file")
  c18 <- check "merge without tau is refused" (not (isRight (validateMerge (MkRawMerge credA [credB] Nothing))))
  c19 <- check "merge with empty tau is refused" (not (isRight (validateMerge (MkRawMerge credA [credB] (Just ([], "x"))))))
  c20 <- check "merge with tau validates" (isRight (validateMerge (MkRawMerge credA [credB] src)))
  c21 <- check "merge into authorship is refused" (not (isRight (validateMerge (MkRawMerge auth [credB] src))))

  if all id [c1, c2, c3, c4, c5, c6, c7, c8, c9, c10, c11, c12, c13, c14, c15, c16, c17, c18, c19, c20, c21]
    then putStrLn "CORE: PASS"
    else do putStrLn "CORE: FAIL"
            exitWith (ExitFailure 1)
