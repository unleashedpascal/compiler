{ %FAIL }

program tw42263;

{$mode objfpc}
{$modeswitch arrayoperators}

var
  ints: array of longint;
  bytes: array of byte;
begin
  ints := [300, 400];
  bytes := [1, 2];
  bytes := bytes+ints;
end.
