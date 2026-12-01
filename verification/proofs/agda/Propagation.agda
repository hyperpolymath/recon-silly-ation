-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
--
-- Ledger rows R-1 and R-2 (docs/status/PROOF-STATUS.adoc; ultraplan §6).
--
-- A slot's domain is a finite list of observations. A narrowing step keeps
-- the observations a predicate keeps, and the predicate may look at the
-- whole current domain (an observation survives while something supports
-- it). Propagation applies the step until it removes nothing.
--
--   R-1  domains only shrink:  propagate xs ⊑ xs  (an order-preserving
--        sub-list), at every step of the way
--   R-2  propagation terminates (structural recursion, no TERMINATING
--        pragma) at a fixpoint: step (propagate xs) ≡ propagate xs,
--        and it is idempotent:  propagate (propagate xs) ≡ propagate xs
--
-- The fuel is length xs + 1; the proof that it is always enough is that a
-- step that removes something strictly shortens the list.
--
-- Checked with: agda --safe --without-K --cubical-compatible, and no
-- warnings: everything matches on List, Bool, ⊤ and ⊥, never on an indexed
-- family. No postulates.

module Propagation where

open import Data.Bool using (Bool; true; false; if_then_else_; not; _∧_; T)
open import Data.Empty using (⊥; ⊥-elim)
open import Data.List using (List; []; _∷_; length)
open import Data.Nat using (ℕ; zero; suc; _≤_; _<_; s≤s; s≤s⁻¹)
open import Data.Nat.Properties using (≤-refl; m≤n⇒m≤1+n; <-≤-trans; n≮0)
open import Data.Product using (_×_; _,_)
open import Data.Sum using (_⊎_; inj₁; inj₂)
open import Data.Unit using (⊤; tt)
open import Relation.Binary.PropositionalEquality using (_≡_; refl; cong; subst; sym)

--------------------------------------------------------------------------------
-- Sub-lists and filtering
--------------------------------------------------------------------------------

module _ {A : Set} where

  -- xs ⊑ ys: xs is ys with some elements removed, order kept.
  infix 4 _⊑_
  _⊑_ : List A → List A → Set
  []       ⊑ _        = ⊤
  (x ∷ xs) ⊑ []       = ⊥
  (x ∷ xs) ⊑ (y ∷ ys) = (x ≡ y × xs ⊑ ys) ⊎ ((x ∷ xs) ⊑ ys)

  ⊑-refl : (xs : List A) → xs ⊑ xs
  ⊑-refl []       = tt
  ⊑-refl (x ∷ xs) = inj₁ (refl , ⊑-refl xs)

  ⊑-drop : (xs : List A) {y : A} {ys : List A} → xs ⊑ ys → xs ⊑ (y ∷ ys)
  ⊑-drop []       _ = tt
  ⊑-drop (x ∷ xs) p = inj₂ p

  ⊑-trans : (xs ys zs : List A) → xs ⊑ ys → ys ⊑ zs → xs ⊑ zs
  ⊑-trans []       _        _        _ _ = tt
  ⊑-trans (x ∷ xs) []       _        () _
  ⊑-trans (x ∷ xs) (y ∷ ys) []       _ ()
  ⊑-trans (x ∷ xs) (y ∷ ys) (z ∷ zs) (inj₁ (refl , p)) (inj₁ (refl , q)) =
    inj₁ (refl , ⊑-trans xs ys zs p q)
  ⊑-trans (x ∷ xs) (y ∷ ys) (z ∷ zs) (inj₂ p) (inj₁ (refl , q)) =
    inj₂ (⊑-trans (x ∷ xs) ys zs p q)
  ⊑-trans (x ∷ xs) (y ∷ ys) (z ∷ zs) p (inj₂ q) =
    inj₂ (⊑-trans (x ∷ xs) (y ∷ ys) zs p q)

  -- Keep the elements p keeps.
  keepIf : (A → Bool) → List A → List A
  keepIf p []       = []
  keepIf p (x ∷ xs) = if p x then x ∷ keepIf p xs else keepIf p xs

  -- Does p keep every element?
  keepsAll : (A → Bool) → List A → Bool
  keepsAll p []       = true
  keepsAll p (x ∷ xs) = p x ∧ keepsAll p xs

  keepIf-⊑ : (p : A → Bool) (xs : List A) → keepIf p xs ⊑ xs
  keepIf-⊑ p []       = tt
  keepIf-⊑ p (x ∷ xs) with p x
  ... | true  = inj₁ (refl , keepIf-⊑ p xs)
  ... | false = ⊑-drop (keepIf p xs) (keepIf-⊑ p xs)

  keepIf-≤ : (p : A → Bool) (xs : List A) → length (keepIf p xs) ≤ length xs
  keepIf-≤ p []       = ≤-refl
  keepIf-≤ p (x ∷ xs) with p x
  ... | true  = s≤s (keepIf-≤ p xs)
  ... | false = m≤n⇒m≤1+n (keepIf-≤ p xs)

  -- If p keeps everything, keeping is the identity.
  keepIf-all : (p : A → Bool) (xs : List A) → T (keepsAll p xs) → keepIf p xs ≡ xs
  keepIf-all p []       _ = refl
  keepIf-all p (x ∷ xs) h with p x
  ... | true  = cong (x ∷_) (keepIf-all p xs h)
  ... | false = ⊥-elim h

  -- If p removes something, the list gets strictly shorter.
  keepIf-< : (p : A → Bool) (xs : List A) → T (not (keepsAll p xs)) →
             length (keepIf p xs) < length xs
  keepIf-< p []       h = ⊥-elim h
  keepIf-< p (x ∷ xs) h with p x
  ... | true  = s≤s (keepIf-< p xs h)
  ... | false = s≤s (keepIf-≤ p xs)

--------------------------------------------------------------------------------
-- Propagation
--------------------------------------------------------------------------------

-- A narrowing: given the current domain, which observations survive.
record Narrowing (A : Set) : Set where
  field
    keep : List A → A → Bool

module Propagate {A : Set} (N : Narrowing A) where

  open Narrowing N

  step : List A → List A
  step xs = keepIf (keep xs) xs

  -- Nothing would be removed.
  stable : List A → Bool
  stable xs = keepsAll (keep xs) xs

  -- Apply the step until it removes nothing, at most n times.
  iterate : ℕ → List A → List A
  iterate zero    xs = xs
  iterate (suc n) xs = if stable xs then xs else iterate n (step xs)

  propagate : List A → List A
  propagate xs = iterate (suc (length xs)) xs

  -- R-1: domains only shrink, at every fuel.
  iterate-⊑ : (n : ℕ) (xs : List A) → iterate n xs ⊑ xs
  iterate-⊑ zero    xs = ⊑-refl xs
  iterate-⊑ (suc n) xs with stable xs
  ... | true  = ⊑-refl xs
  ... | false = ⊑-trans (iterate n (step xs)) (step xs) xs
                  (iterate-⊑ n (step xs)) (keepIf-⊑ (keep xs) xs)

  R-1 : (xs : List A) → propagate xs ⊑ xs
  R-1 xs = iterate-⊑ (suc (length xs)) xs

  -- A Bool and the evidence of its value, without matching on equality.
  T-true : (b : Bool) → b ≡ true → T b
  T-true b eq = subst T (sym eq) tt

  T-not-false : (b : Bool) → b ≡ false → T (not b)
  T-not-false b eq = subst (λ c → T (not c)) (sym eq) tt

  -- Fuel above the length is enough: iterating reaches a stable domain.
  iterate-stable : (n : ℕ) (xs : List A) → length xs < n → T (stable (iterate n xs))
  iterate-stable zero    xs h = ⊥-elim (n≮0 h)
  iterate-stable (suc n) xs h with stable xs in eq
  ... | true  = T-true (stable xs) eq
  ... | false = iterate-stable n (step xs)
                  (<-≤-trans (keepIf-< (keep xs) xs (T-not-false (stable xs) eq))
                             (s≤s⁻¹ h))

  -- R-2, first half: propagation ends at a fixpoint of the step.
  R-2-fixpoint : (xs : List A) → step (propagate xs) ≡ propagate xs
  R-2-fixpoint xs =
    keepIf-all (keep (propagate xs)) (propagate xs)
      (iterate-stable (suc (length xs)) xs ≤-refl)

  -- On a stable domain, iterating with any positive fuel returns it.
  iterate-on-stable : (n : ℕ) (ys : List A) → T (stable ys) → iterate (suc n) ys ≡ ys
  iterate-on-stable n ys h with stable ys
  ... | true  = refl
  ... | false = ⊥-elim h

  -- R-2, second half: propagating again changes nothing.
  R-2-idempotent : (xs : List A) → propagate (propagate xs) ≡ propagate xs
  R-2-idempotent xs =
    iterate-on-stable (length (propagate xs)) (propagate xs)
      (iterate-stable (suc (length xs)) xs ≤-refl)
