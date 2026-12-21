unit unested_generics_type_cross_unit_14;

{$mode unleashed}

interface

type
  TKind = (kdFoo, kdBar);

  TOuter<T> = class
  type
    TNode<K> = class
    type
      TPair = record
        key: K;
        value: T;
      end;
    strict private
      fPair: TPair;
      fKind: TKind;
    public
      procedure assign(const key: K; const val: T);
      function pair: TPair;
      function describe: string;
    end;
  end;

  TIntOuter = TOuter<integer>;
  TCharNode = TOuter<integer>.TNode<char>;

implementation

procedure TOuter<T>.TNode<K>.assign(const key: K; const val: T);
begin
  fPair.key := key;
  fPair.value := val;
  fKind := kdBar;
end;

function TOuter<T>.TNode<K>.pair: TPair;
begin
  result := fPair;
end;

function TOuter<T>.TNode<K>.describe: string;
begin
  WriteStr(result, fPair.key, '=', fPair.value, ':', fKind);
end;

end.
