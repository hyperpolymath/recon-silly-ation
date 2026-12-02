-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
||| Watched to fail (R-5 b): provenance that names no surface is not a tau.
module EmptyTau

import Data.List
import Recon.Graph

bad : Tau
bad = MkTau [] IsNonEmpty "no surface"
