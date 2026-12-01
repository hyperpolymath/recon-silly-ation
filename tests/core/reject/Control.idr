-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| Control for the reject files: the same shapes, admissible, must
||| typecheck. If this one fails, the rejections above prove nothing.
module Control

import Data.So
import Data.List.Quantifiers
import Data.List
import Recon.Graph

okEdge : GEdge
okEdge = MkGEdge (MkNode "credit:README.adoc" (MkCls Credit PerFile))
                 (MkNode "credit:EXPLAINME.adoc" (MkCls Credit PerFile)) Exists Oh

tau : Tau
tau = MkTau ["git-log"] IsNonEmpty "same holder"

okMerge : CreditMerge
okMerge = Fused tau (MkNode "credit:README.adoc" (MkCls Credit PerFile))
                [MkNode "credit:EXPLAINME.adoc" (MkCls Credit PerFile)] [Oh, Oh]
