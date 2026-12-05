"""Unit tests for near-duplicate name rules (no engine, no user files).

Asserts: different invoice numbers are NOT near-dupes; same-number / draft-final still allowed.
"""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'engine'))
from fwengine.dupes import (
    series_id, different_numbered_docs, shingles, NEAR_VEC, NEAR_JACCARD, NEAR_CONTAIN,
)

ok = fail = 0

def check(name, cond, extra=''):
    global ok, fail
    if cond:
        ok += 1
        print('  ok  ', name)
    else:
        fail += 1
        print('  FAIL', name, extra)


# --- series_id parsing ---
check('Invoice 173.pdf', series_id('Invoice 173.pdf') == ('invoice', 173))
check('INV-187.pdf', series_id('INV-187.pdf') == ('invoice', 187))
check('Tax Invoice 42.pdf', series_id('Tax Invoice 42.pdf') == ('invoice', 42))
check('Quote #9.docx', series_id('Quote #9.docx') == ('quote', 9))
check('draft notes.md has no series', series_id('student pricing (old).md') is None)
check('Hilux has no series', series_id('Hilux service.docx') is None)

# --- different numbers must reject ---
check('Invoice 173 vs 187 rejected', different_numbered_docs('Invoice 173.pdf', 'Invoice 187.pdf'))
check('INV synonym vs Invoice different numbers', different_numbered_docs('INV-173.pdf', 'Invoice 187.pdf'))
check('path with dirs still works', different_numbered_docs(
    r'C:\Users\user\OneDrive\ClientA\Invoice 173.pdf',
    r'C:\Users\user\OneDrive\ClientA\Invoice 187.pdf'))

# --- same number / no number still allowed (rule returns False = do not reject) ---
check('same invoice number allowed', not different_numbered_docs('Invoice 173.pdf', 'Invoice 173 final.pdf'))
check('draft/final notes allowed', not different_numbered_docs(
    'Student pricing - full notes.md', 'student pricing (old).md'))
check('Hilux related names allowed', not different_numbered_docs(
    'Hilux service.docx', 'Hilux service - copy for insurance.docx'))
check('quote vs invoice different families not rejected by this rule',
      not different_numbered_docs('Quote 10.pdf', 'Invoice 10.pdf'))

# --- shared boilerplate text still looks "near" by shingles, but name rule blocks invoices ---
HEADER = (
    'Example Insurance Brokers Pty Ltd VAT 4000000000 '
    'Tax Invoice Bank details FNB Account 62123456789 Branch 250655 '
    'Payment terms 30 days Thank you for your business '
)
body_173 = HEADER + 'Invoice number 173 Period March 2026 Premium due R 4500.00 Policy CAR-9001'
body_187 = HEADER + 'Invoice number 187 Period April 2026 Premium due R 4500.00 Policy CAR-9001'
A, B = shingles(body_173), shingles(body_187)
inter = len(set(A.tolist()) & set(B.tolist())) if len(A) and len(B) else 0
# use numpy intersect like production
import numpy as np
inter = len(np.intersect1d(A, B, assume_unique=True))
jac = inter / (len(A) + len(B) - inter)
con = inter / min(len(A), len(B))
print('     invoice boilerplate overlap jac=%.3f con=%.3f (would pass content bar: %s)' % (
    jac, con, jac >= NEAR_JACCARD or con >= NEAR_CONTAIN))
check('boilerplate invoices WOULD pass content thresholds alone',
      jac >= NEAR_JACCARD or con >= NEAR_CONTAIN,
      'jac=%.3f con=%.3f' % (jac, con))
check('name rule still blocks them despite high overlap',
      different_numbered_docs('Invoice 173.pdf', 'Invoice 187.pdf'))

# draft/final style: related names, mostly shared content — name rule must NOT block
draft = HEADER + 'Meeting notes student pricing version one early draft discuss discount codes'
final = HEADER + 'Meeting notes student pricing version two final draft discuss discount codes and launch'
D, F = shingles(draft), shingles(final)
inter2 = len(np.intersect1d(D, F, assume_unique=True))
jac2 = inter2 / (len(D) + len(F) - inter2)
con2 = inter2 / min(len(D), len(F))
print('     draft/final overlap jac=%.3f con=%.3f' % (jac2, con2))
check('draft/final related names not blocked by series rule',
      not different_numbered_docs('student pricing (old).md', 'Student pricing - full notes.md'))
check('draft/final can still clear content bar',
      jac2 >= NEAR_JACCARD or con2 >= NEAR_CONTAIN,
      'jac=%.3f con=%.3f' % (jac2, con2))

check('NEAR_VEC documented bump', NEAR_VEC == 0.92)
check('NEAR_JACCARD unchanged', NEAR_JACCARD == 0.60)
check('NEAR_CONTAIN unchanged', NEAR_CONTAIN == 0.80)

print('RESULT ok=%d fail=%d' % (ok, fail))
sys.exit(0 if fail == 0 else 1)
