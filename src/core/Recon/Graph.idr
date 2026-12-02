-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| The constraint graph, reference version (ADR 0003), and obligation R-5.
|||
||| Slots are the nodes and constraints the edges (ultraplan §4.1). Each slot
||| has a class: what kind of fact it holds, and whether the fact is about one
||| file or the whole repository.
|||
||| R-5, attribution locality, has two halves:
|||   (a) no path joins a per-file credit slot to a repo-wide authorship slot;
|||   (b) every credit merge carries its provenance `tau` (`Fused tau`); a
|||       merge without it does not validate.
|||
||| Propagation is arc consistency, which narrows both ends of a constraint,
||| so a path here is undirected: an edge from authorship into credit would
||| carry narrowing out of credit as well. Half (a) therefore needs every edge
||| to keep both ends on the same side of the per-file credit zone. `GEdge`
||| asks for exactly that as a field, so an edge across the zone cannot be
||| built, and `zoneClosed` shows that no walk leaves the zone. Half (b): the
||| only constructor of `CreditMerge` is `Fused`, which takes `tau`; there is
||| no `Conflated` (trope-checker's shape), and `validateMerge` refuses a raw
||| merge without `tau` (`noTauNoMerge`).
module Recon.Graph

import Data.So
import Data.List
import Data.List.Elem
import Data.List.Quantifiers
import public Recon.Core

%default total

--------------------------------------------------------------------------------
-- Slot classes
--------------------------------------------------------------------------------

||| What a slot is about. Only `Credit` and `Authorship` matter to R-5.
public export
data Kind = Identity | Licence | Reference | Symbol | Claim | Credit | Authorship

||| Whether a fact is about one file or about the whole repository.
public export
data Scope = PerFile | RepoWide

||| A slot's class.
public export
record Cls where
  constructor MkCls
  kind  : Kind
  scope : Scope

||| The per-file credit zone: slots that say who made one file.
public export
creditLocal : Cls -> Bool
creditLocal (MkCls Credit PerFile) = True
creditLocal _ = False

||| True when both sides are in the zone, or both are outside it.
public export
sameZone : Bool -> Bool -> Bool
sameZone True True = True
sameZone False False = True
sameZone _ _ = False

||| An edge between two classes is admissible when it does not cross the zone.
public export
admissible : Cls -> Cls -> Bool
admissible a b = sameZone (creditLocal a) (creditLocal b)

--------------------------------------------------------------------------------
-- Nodes, edges, walks
--------------------------------------------------------------------------------

||| A slot in the graph, named as in its `Slot`.
public export
record Node where
  constructor MkNode
  name : String
  cls  : Cls

||| The relation a constraint states (ultraplan §4.1). Path absence is not a
||| relation: it is R-5, a property of the whole graph.
public export
data Relation
  = ||| Equality through a declared comparison map, named.
    AgreeModulo String
  | ||| The target exists (a link target in the filesystem).
    Exists
  | ||| The two sides name the same set (Idris2 and Zig exports).
    Bijection
  | ||| An order (completion at most evidence over required).
    Order

||| A constraint between two slots. `ok` is the evidence that it does not
||| cross the per-file credit zone; without it there is no edge.
public export
record GEdge where
  constructor MkGEdge
  from : Node
  to   : Node
  rel  : Relation
  ok   : So (admissible from.cls to.cls)

||| An undirected walk along a list of edges: each step goes along an edge
||| in either direction.
public export
data Walk : (es : List GEdge) -> (x : Node) -> (y : Node) -> Type where
  Stop : Walk es x x
  Fwd  : {e : GEdge} -> Elem e es -> x = e.from -> Walk es e.to y -> Walk es x y
  Bwd  : {e : GEdge} -> Elem e es -> x = e.to -> Walk es e.from y -> Walk es x y

--------------------------------------------------------------------------------
-- R-5 (a): no walk leaves the per-file credit zone, in either direction
--------------------------------------------------------------------------------

forward : (p, q : Bool) -> So p -> So (sameZone p q) -> So q
forward True True _ _ = Oh
forward True False _ Oh impossible
forward False _ Oh _ impossible

backward : (p, q : Bool) -> So q -> So (sameZone p q) -> So p
backward True True _ _ = Oh
backward False True _ Oh impossible
backward _ False Oh _ impossible

forwardOut : (p, q : Bool) -> So (not p) -> So (sameZone p q) -> So (not q)
forwardOut False False _ _ = Oh
forwardOut False True _ Oh impossible
forwardOut True _ Oh _ impossible

backwardOut : (p, q : Bool) -> So (not q) -> So (sameZone p q) -> So (not p)
backwardOut False False _ _ = Oh
backwardOut True False _ Oh impossible
backwardOut _ True Oh _ impossible

||| Every slot a walk reaches from inside the zone is inside it.
export
zoneClosed : Walk es x y -> So (creditLocal x.cls) -> So (creditLocal y.cls)
zoneClosed Stop s = s
zoneClosed (Fwd {e} _ Refl w) s =
  zoneClosed w (forward (creditLocal e.from.cls) (creditLocal e.to.cls) s e.ok)
zoneClosed (Bwd {e} _ Refl w) s =
  zoneClosed w (backward (creditLocal e.from.cls) (creditLocal e.to.cls) s e.ok)

||| And every slot a walk reaches from outside the zone is outside it.
export
outsideClosed : Walk es x y -> So (not (creditLocal x.cls)) -> So (not (creditLocal y.cls))
outsideClosed Stop s = s
outsideClosed (Fwd {e} _ Refl w) s =
  outsideClosed w (forwardOut (creditLocal e.from.cls) (creditLocal e.to.cls) s e.ok)
outsideClosed (Bwd {e} _ Refl w) s =
  outsideClosed w (backwardOut (creditLocal e.from.cls) (creditLocal e.to.cls) s e.ok)

||| R-5 (a): in any graph whose edges are `GEdge`s, no walk joins a per-file
||| credit slot to a repo-wide authorship slot, in either direction.
export
r5Locality : (es : List GEdge) -> Walk es x y ->
             x.cls = MkCls Credit PerFile -> y.cls = MkCls Authorship RepoWide -> Void
r5Locality es w px py =
  let s = zoneClosed w (rewrite px in Oh) in absurd (replace {p = So . creditLocal} py s)

||| The same from the other end.
export
r5LocalityBack : (es : List GEdge) -> Walk es y x ->
                 x.cls = MkCls Credit PerFile -> y.cls = MkCls Authorship RepoWide -> Void
r5LocalityBack es w px py =
  let s = outsideClosed w (rewrite py in Oh) in absurd (replace {p = So . not . creditLocal} px s)

--------------------------------------------------------------------------------
-- Building edges from input
--------------------------------------------------------------------------------

||| Why a constraint read from input was not admitted to the graph.
public export
data EdgeRefusal : Type where
  ||| It would join the per-file credit zone to the rest of the graph.
  CrossesCreditZone : (from : String) -> (to : String) -> EdgeRefusal

||| Admit a constraint, or refuse it. The edge, when there is one, carries
||| the evidence `GEdge` asks for.
export
mkEdge : (from, to : Node) -> Relation -> Either EdgeRefusal GEdge
mkEdge from to rel = case choose (admissible from.cls to.cls) of
  Left ok => Right (MkGEdge from to rel ok)
  Right _ => Left (CrossesCreditZone from.name to.name)

--------------------------------------------------------------------------------
-- R-5 (b): credit merges carry tau
--------------------------------------------------------------------------------

||| The provenance of a credit merge: the surfaces that show the credits are
||| one, at least one, and the reason.
public export
record Tau where
  constructor MkTau
  sources  : List SurfaceId
  0 nonEmpty : NonEmpty sources
  reason   : String

||| A merge of per-file credit slots. Its only constructor is `Fused`: a
||| merge without `tau` is not representable, and neither is one that pulls
||| a slot from outside the zone (which would widen credit).
public export
data CreditMerge : Type where
  Fused : (tau : Tau) -> (into : Node) -> (others : List Node) ->
          (0 local : All (\n => So (creditLocal n.cls)) (into :: others)) ->
          CreditMerge

||| Every merge has its provenance.
export
tauOf : CreditMerge -> Tau
tauOf (Fused tau _ _ _) = tau

||| A merge as read from input, before validation.
public export
record RawMerge where
  constructor MkRawMerge
  into   : Node
  others : List Node
  tau    : Maybe (List SurfaceId, String)

allLocal : (ns : List Node) -> Maybe (All (\n => So (creditLocal n.cls)) ns)
allLocal [] = Just []
allLocal (n :: ns) = case choose (creditLocal n.cls) of
  Left s => map (s ::) (allLocal ns)
  Right _ => Nothing

||| Validate a raw merge.
export
validateMerge : RawMerge -> Either String CreditMerge
validateMerge (MkRawMerge _ _ Nothing) =
  Left "a credit merge without its provenance (tau) does not validate"
validateMerge (MkRawMerge _ _ (Just ([], _))) =
  Left "a credit merge's provenance names no surface"
validateMerge (MkRawMerge into others (Just (s :: ss, why))) =
  case allLocal (into :: others) of
    Nothing => Left "a credit merge may join only per-file credit slots"
    Just loc => Right (Fused (MkTau (s :: ss) IsNonEmpty why) into others loc)

||| R-5 (b): a raw merge without `tau` never validates.
export
noTauNoMerge : {0 m : CreditMerge} -> (r : RawMerge) -> r.tau = Nothing -> validateMerge r = Right m -> Void
noTauNoMerge (MkRawMerge _ _ Nothing) _ Refl impossible
noTauNoMerge (MkRawMerge _ _ (Just _)) Refl _ impossible
