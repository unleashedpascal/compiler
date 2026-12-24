program tw42263;

{$mode objfpc}{$H+}
{$modeswitch arrayoperators}

type
  tparent = class
  end;
  tchild = class(tparent)
  end;
  tbytearr = array of byte;
  tsmall = 0..255;

var
  b1: tbytearr;
  b2: array of byte;
  b3: array of tsmall;
  parents: array of tparent;
  children: array of tchild;
  ptrs: array of pointer;
  chars: array of pchar;
  i: longint;
begin
  b1 := [1, 2];
  b2 := [3];
  b3 := [4];
  b1 := b1+b2+b3;
  if length(b1)<>4 then
    halt(1);
  for i := 0 to 3 do
    if b1[i]<>i+1 then
      halt(2);
  setlength(parents, 1);
  setlength(children, 2);
  parents := parents+children;
  if length(parents)<>3 then
    halt(3);
  setlength(ptrs, 1);
  setlength(chars, 1);
  ptrs := ptrs+chars;
  if length(ptrs)<>2 then
    halt(4);
  writeln('ok');
end.
