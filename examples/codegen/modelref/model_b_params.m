% model_b's PreLoadFcn. Defines GainB in the base workspace.
%
% The filename below is BUILT AT RUNTIME. That is the point: a literal
% run('model_b_extra.m') is found by a text scan of this file, so it is not
% an indirection at all. A computed name is invisible to static analysis and
% only a runtime capture can see it.

% Copyright 2026 The MathWorks, Inc.

half = 'extra';
run(['model_b_' half '.m']);
GainB = GainB_raw;
