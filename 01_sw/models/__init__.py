"""
Receiver models, the part that becomes RTL.

Every module has a floating-point version (*_float) and later a bit-true one (*_fxp) with the same shapes. Data between
modules are real values, never integer words, so both versions can be mixed freely.

Order of the data: one subcarrier at a time. N = number of channel matrices (frames x subcarriers), S = vectors received
through the same matrix.
"""
