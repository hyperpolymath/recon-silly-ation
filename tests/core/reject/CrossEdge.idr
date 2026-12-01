-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| Watched to fail (R-5 a): an edge from a per-file credit slot to a
||| repo-wide authorship slot must not typecheck. tests/core_check.sh
||| requires this file to be rejected.
module CrossEdge

import Data.So
import Recon.Graph

bad : GEdge
bad = MkGEdge (MkNode "credit:README.adoc" (MkCls Credit PerFile))
              (MkNode "authorship" (MkCls Authorship RepoWide)) Exists Oh
