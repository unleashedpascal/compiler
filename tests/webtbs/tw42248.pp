program tw42248;

{$mode objfpc}{$H+}
{$modeswitch anonymousfunctions}
{$modeswitch functionreferences}

{ a function reference as the element type of an array }

type
  tfuncs = array of reference to function(n: longint): longint;
  trec = record
    list: array of reference to procedure(var total: longint);
    pair: array[0..1] of reference to function(const s: string): string;
  end;

var
  globals: array[1..2, 0..1] of reference to function(a, b: longint): longint;
  matrix: array of array of reference to function(n: longint): longint;

function twice(n: longint): longint;
begin
  result:=n*2;
end;

procedure run;
var
  actions: array of reference to procedure(n: longint);
  funcs: tfuncs;
  r: trec;
  total, sum, bias, i: longint;
begin
  bias:=10;
  sum:=0;
  actions:=[
    procedure(n: longint) begin inc(sum,n); end,
    procedure(n: longint) begin inc(sum,n*2+bias); end];
  for i:=0 to high(actions) do
    actions[i](i+1);
  if sum<>15 then
    halt(1);
  funcs:=[@twice,function(n: longint): longint begin result:=n+bias; end];
  if (funcs[0](4)<>8) or (funcs[1](4)<>14) then
    halt(2);
  total:=0;
  setlength(r.list,2);
  r.list[0]:=procedure(var total: longint) begin inc(total,5); end;
  r.list[1]:=procedure(var total: longint) begin total:=total*3; end;
  for i:=0 to high(r.list) do
    r.list[i](total);
  if total<>15 then
    halt(3);
  r.pair[0]:=function(const s: string): string begin result:=s+'!'; end;
  r.pair[1]:=function(const s: string): string begin result:=upcase(s); end;
  if r.pair[1](r.pair[0]('hello'))<>'HELLO!' then
    halt(4);
  globals[2,1]:=function(a, b: longint): longint begin result:=a*b; end;
  if (globals[2,1](3,4)<>12) or assigned(globals[1,0]) then
    halt(5);
  setlength(matrix,2,2);
  matrix[1][0]:=function(n: longint): longint begin result:=-n; end;
  if (matrix[1][0](7)<>-7) or assigned(matrix[0][0]) then
    halt(6);
  setlength(actions,0);
  if length(actions)<>0 then
    halt(7);
end;

begin
  run;
  writeln('ok');
end.
