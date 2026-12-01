-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| The reconciliation core, reference version (ADR 0003).
|||
||| One fact slot: the values every surface states for one fact, the map
||| through which they are compared, and the slot's authority, if the deed
||| declares one (ultraplan §4.1). `classify` gives the slot's outcome
||| (§4.2): all agree, a proposal along the authority edge, or a finding for
||| review. `apply` turns a proposal into patches, or refuses it.
|||
||| The engineering obligations hold by construction: a `Proposal s` value
||| cannot be built without the evidence its type asks for, so `classify`
||| typechecking is the proof that every proposal it returns has it.
|||   R-7  a proposal exists only along the slot's declared authority edge;
|||   R-4  it edits only observations in the slot's own domain;
|||   R-6a it records the (surface, sha256) of every observation it read;
|||   R-6b applying it is refused unless every recorded hash is current;
|||   D152 a patch writes the authority's literal value, never a folded one.
||| The Zig implementation is checked against this one by a conformance
||| corpus; these proofs are about this reference, not the Zig code.
module Recon.Core

import Data.List
import Data.List.Elem
import Data.List.Quantifiers
import Decidable.Equality

%default total

--------------------------------------------------------------------------------
-- Observations, domains, slots
--------------------------------------------------------------------------------

||| A surface: a file or API view, named by its repository path.
public export
SurfaceId : Type
SurfaceId = String

||| The sha256 of a surface's bytes as read, in hex.
public export
Hash : Type
Hash = String

||| One value a surface states for a slot, and where it was read.
public export
record Obs (v : Type) where
  constructor MkObs
  value   : v
  surface : SurfaceId
  start   : Nat
  end     : Nat
  hash    : Hash

||| What a proposal records about an observation it read.
public export
readOf : Obs v -> (SurfaceId, Hash)
readOf o = (o.surface, o.hash)

||| A fact slot. `key` is the declared comparison map (for example NFC then
||| case folding): two observations agree when their keys are equal. The
||| authority comes from the deed's (anchor) clause, never from the tool.
public export
record Slot (v : Type) (k : Type) where
  constructor MkSlot
  name      : String
  key       : v -> k
  authority : Maybe SurfaceId
  domain    : List (Obs v)

--------------------------------------------------------------------------------
-- Proposals: the obligations are the fields
--------------------------------------------------------------------------------

||| A proposal to narrow a slot to its authority's value. Every field after
||| `auth` and `edits` is evidence, erased at run time.
public export
record Proposal {0 v : Type} {0 k : Type} (s : Slot v k) where
  constructor MkProposal
  auth     : Obs v
  ||| R-7: the proposal follows the slot's declared authority edge.
  0 isAuth : s.authority = Just auth.surface
  ||| The authority's observation is one the slot actually read.
  0 authIn : Elem auth s.domain
  edits    : List (Obs v)
  ||| R-4: every edit is an observation of this slot.
  0 confined : All (\e => Elem e s.domain) edits
  reads    : List (SurfaceId, Hash)
  ||| R-6a: every observation of the slot is recorded with its hash.
  0 readsAll : All (\o => Elem (readOf o) reads) s.domain

||| The outcome for one slot (ultraplan §4.2).
public export
data Outcome : Slot v k -> Type where
  ||| All observations agree under the comparison map (or there are none).
  Agree    : Outcome s
  ||| They disagree and the slot's authority settles it.
  Propose  : Proposal s -> Outcome s
  ||| They disagree and nothing licenses a choice: a finding for review.
  ||| `why` says whether there was no authority, or the authority did not
  ||| state the fact, or stated it inconsistently.
  Review   : (why : String) -> Outcome s

--------------------------------------------------------------------------------
-- List lemmas (no escape hatches)
--------------------------------------------------------------------------------

||| An element of a filtered list is an element of the list.
export
elemFilter : {p : a -> Bool} -> (xs : List a) -> Elem x (filter p xs) -> Elem x xs
elemFilter [] el = absurd el
elemFilter (y :: ys) el with (p y)
  elemFilter (y :: ys) Here | True = Here
  elemFilter (y :: ys) (There el') | True = There (elemFilter ys el')
  elemFilter (y :: ys) el | False = There (elemFilter ys el)

||| Every element of a filtered list is in the list.
export
allElemFilter : {p : a -> Bool} -> (xs : List a) -> All (\e => Elem e xs) (filter p xs)
allElemFilter xs = go (filter p xs) (\el => elemFilter xs el)
  where
    go : (ys : List a) -> ({0 y : a} -> Elem y ys -> Elem y xs) -> All (\e => Elem e xs) ys
    go [] _ = []
    go (y :: ys) inc = inc Here :: go ys (\el => inc (There el))

||| Every element's image is in the mapped list.
export
allElemMap : (f : a -> b) -> (xs : List a) -> All (\x => Elem (f x) (map f xs)) xs
allElemMap f [] = []
allElemMap f (x :: xs) = Here :: mapProperty There (allElemMap f xs)

--------------------------------------------------------------------------------
-- Classification
--------------------------------------------------------------------------------

||| Decidable equality as a Bool.
public export
sameKey : DecEq k => k -> k -> Bool
sameKey x y = case decEq x y of
  Yes _ => True
  No _ => False

||| True when every observation's key equals the first one's.
public export
allAgree : DecEq k => (v -> k) -> List (Obs v) -> Bool
allAgree key [] = True
allAgree key (o :: os) = all (\x => sameKey (key x.value) (key o.value)) os

||| The first observation read from surface `a`, with the evidence that it is
||| in the list and comes from `a`.
public export
findFrom : (a : SurfaceId) -> (os : List (Obs v)) ->
           Maybe (o : Obs v ** (Elem o os, a = o.surface))
findFrom a [] = Nothing
findFrom a (o :: os) = case decEq a o.surface of
  Yes prf => Just (o ** (Here, prf))
  No _ => case findFrom a os of
    Just (o' ** (el, prf)) => Just (o' ** (There el, prf))
    Nothing => Nothing

||| Classify one slot. Typechecking this function discharges R-4, R-6a and
||| R-7 for every proposal it returns: `MkProposal` will not accept the
||| fields without their evidence.
export
classify : DecEq k => (s : Slot v k) -> Outcome s
classify s =
  if allAgree s.key s.domain
    then Agree
    else byAuthority s.authority Refl
  where
    -- An observation to edit: its key differs from the authority's.
    disagrees : Obs v -> Obs v -> Bool
    disagrees au o = not (sameKey (s.key o.value) (s.key au.value))

    -- The observations disagree. The authority's own observations must
    -- agree with each other; otherwise it is no help and the slot goes to
    -- review.
    byAuthority : (auth : Maybe SurfaceId) -> s.authority = auth -> Outcome s
    byAuthority Nothing _ = Review "no authority is declared for this slot"
    byAuthority (Just a) prf =
      if not (allAgree s.key (filter (\o => o.surface == a) s.domain))
        then Review "the authority states this fact inconsistently"
        else case findFrom a s.domain of
          Nothing => Review "the authority does not state this fact"
          Just (au ** (el, same)) =>
            Propose (MkProposal au (rewrite sym same in prf) el
                       (filter (disagrees au) s.domain)
                       (allElemFilter {p = disagrees au} s.domain)
                       (map readOf s.domain) (allElemMap readOf s.domain))

--------------------------------------------------------------------------------
-- Patches and apply
--------------------------------------------------------------------------------

||| One edit: replace the span of an observation with a value.
public export
record Patch (v : Type) where
  constructor MkPatch
  surface : SurfaceId
  start   : Nat
  end     : Nat
  value   : v

||| The patches a proposal makes: each edit's span gets the authority's
||| literal value.
public export
patches : {0 s : Slot v k} -> Proposal s -> List (Patch v)
patches p = map (\e => MkPatch e.surface e.start e.end p.auth.value) p.edits

||| D152: every patch writes the authority's literal value, never the folded
||| key the comparison used.
export
patchesWriteAuthority : {0 s : Slot v k} -> (p : Proposal s) ->
                        All (\pt => pt.value = p.auth.value) (patches p)
patchesWriteAuthority p = go p.edits
  where
    go : (es : List (Obs v)) ->
         All (\pt => pt.value = p.auth.value)
             (map (\e => MkPatch e.surface e.start e.end p.auth.value) es)
    go [] = []
    go (e :: es) = Refl :: go es

||| A recorded read is current when the surface's present hash equals it.
public export
Fresh : (current : SurfaceId -> Maybe Hash) -> (SurfaceId, Hash) -> Type
Fresh current r = current (fst r) = Just (snd r)

||| Why a proposal was not applied.
public export
data Refusal : Type where
  ||| A surface changed (or vanished) since it was read: never apply a
  ||| proposal over input that is no longer the input it was made from.
  Stale : SurfaceId -> Refusal

||| Decide freshness for every recorded read, or name the first stale one.
export
checkFresh : (current : SurfaceId -> Maybe Hash) -> (rs : List (SurfaceId, Hash)) ->
             Either Refusal (All (Fresh current) rs)
checkFresh current [] = Right []
checkFresh current (r :: rs) = case decEq (current (fst r)) (Just (snd r)) of
  No _ => Left (Stale (fst r))
  Yes fresh => case checkFresh current rs of
    Left why => Left why
    Right rest => Right (fresh :: rest)

||| R-6b: apply a proposal against the surfaces' current hashes. The patches
||| come only with the evidence that every read the proposal recorded is
||| still current; otherwise the result is a refusal.
export
apply : {0 s : Slot v k} -> (p : Proposal s) -> (current : SurfaceId -> Maybe Hash) ->
        Either Refusal (List (Patch v), All (Fresh current) p.reads)
apply p current = map (\fresh => (patches p, fresh)) (checkFresh current p.reads)
