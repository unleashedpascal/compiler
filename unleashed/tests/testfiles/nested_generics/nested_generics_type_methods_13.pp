program nested_generics_type_methods_13;

{$mode unleashed}

// a generic class and a generic record declared inside a generic class are
// specialized through a specialization of the outer class; their methods see
// the type parameters of both levels

type
  TBase<T> = class
    value: T;
  end;

  TOuter<T> = class
  type
    TNode<K> = class(TBase<T>)
    strict private
      fKey: K;
    public
      procedure assign(const key: K; const val: T);
      function describe: string;
      function tagged<U>(const tag: U): string;
    end;
    TSlot<K> = record
      key: K;
      value: T;
      function describe: string;
    end;
  var
    node: TNode<T>;
    function makeNode: TNode<string>;
  end;

  TWrap<T> = class
  type
    TInner = TOuter<T>;
  end;

procedure TOuter<T>.TNode<K>.assign(const key: K; const val: T);
begin
  fKey := key;
  value := val;
end;

function TOuter<T>.TNode<K>.describe: string;
begin
  WriteStr(result, fKey, '=', value);
end;

function TOuter<T>.TNode<K>.tagged<U>(const tag: U): string;
begin
  WriteStr(result, fKey, '=', value, '/', tag);
end;

function TOuter<T>.TSlot<K>.describe: string;
begin
  WriteStr(result, key, '+', value);
end;

function TOuter<T>.makeNode: TNode<string>;
begin
  result := TNode<string>.Create;
end;

begin
  var a := TOuter<integer>.TNode<string>.Create;
  a.assign('foo', 5);
  if a.describe <> 'foo=5' then halt(1);
  if a.tagged<boolean>(true) <> 'foo=5/TRUE' then halt(2);
  if not (a is TBase<integer>) then halt(3);

  var b := TWrap<char>.TInner.TNode<boolean>.Create;
  b.assign(true, 'x');
  if b.describe <> 'TRUE=x' then halt(4);

  var slot: TOuter<char>.TSlot<byte>;
  slot.key := 7;
  slot.value := 'q';
  if slot.describe <> '7+q' then halt(5);

  var outer := TOuter<integer>.Create;
  var c := outer.makeNode;
  c.assign('bar', 9);
  if c.describe <> 'bar=9' then halt(6);
  outer.node := TOuter<integer>.TNode<integer>.Create;
  outer.node.assign(1, 2);
  if outer.node.describe <> '1=2' then halt(7);

  outer.node.Free;
  outer.Free;
  c.Free;
  b.Free;
  a.Free;
end.
