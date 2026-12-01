-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| Watched to fail (R-5 b): a merge that pulls a repo-wide authorship slot
||| into a credit merge widens credit and must not typecheck.
module WideningMerge

import Data.So
import Data.List.Quantifiers
import Data.List
import Recon.Graph

tau : Tau
tau = MkTau ["git-log"] IsNonEmpty "same holder"

bad : CreditMerge
bad = Fused tau (MkNode "authorship" (MkCls Authorship RepoWide))
            [MkNode "credit:README.adoc" (MkCls Credit PerFile)] [Oh, Oh]
