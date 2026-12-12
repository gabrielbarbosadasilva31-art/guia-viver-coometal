-- Guia Viver Coometal: fotos dos comércios (Básico até 3, Destaque até 8)

create or replace function public.fotos_validas(f text[]) returns boolean
language sql immutable as $$
  select coalesce(bool_and(u ~ '^https://baywxuhjfgblsfyoctwc\.supabase\.co/storage/v1/object/public/fotos/[A-Za-z0-9._-]+\.jpg$'), true)
  from unnest(f) u
$$;

alter table public.vizinhos add column if not exists fotos text[] not null default '{}';
alter table public.vizinhos drop constraint if exists vizinhos_fotos_ok;
alter table public.vizinhos add constraint vizinhos_fotos_ok check (
  public.fotos_validas(fotos) and coalesce(cardinality(fotos),0) <= (case when destaque then 8 else 3 end)
);

create or replace function public.admin_salvar(senha text, tabela text, d jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare nid bigint := (d->>'id')::bigint;
        fts text[] := coalesce(array(select jsonb_array_elements_text(coalesce(d->'fotos','[]'::jsonb))), '{}');
begin
  if not admin_ok(senha) then return null; end if;
  if tabela = 'vizinhos' then
    if nid is null then
      insert into vizinhos(nome,cat,descricao,rua,kw,whatsapp,dias,abre,fecha,verificado,destaque,x,y,fotos)
      values (d->>'nome',d->>'cat',d->>'descricao',d->>'rua',d->>'kw',d->>'whatsapp',
        array(select jsonb_array_elements_text(d->'dias')::int),(d->>'abre')::int,(d->>'fecha')::int,
        coalesce((d->>'verificado')::boolean,false),coalesce((d->>'destaque')::boolean,false),(d->>'x')::int,(d->>'y')::int,fts)
      returning id into nid;
    else
      update vizinhos set nome=d->>'nome',cat=d->>'cat',descricao=d->>'descricao',rua=d->>'rua',kw=d->>'kw',whatsapp=d->>'whatsapp',
        dias=array(select jsonb_array_elements_text(d->'dias')::int),abre=(d->>'abre')::int,fecha=(d->>'fecha')::int,
        verificado=coalesce((d->>'verificado')::boolean,false),destaque=coalesce((d->>'destaque')::boolean,false),x=(d->>'x')::int,y=(d->>'y')::int,
        fotos=fts
      where id = nid;
    end if;
  elsif tabela = 'avisos' then
    if nid is null then insert into avisos(titulo,texto,autor) values (d->>'titulo',d->>'texto',d->>'autor') returning id into nid;
    else update avisos set titulo=d->>'titulo',texto=d->>'texto',autor=d->>'autor' where id = nid; end if;
  elsif tabela = 'contatos' then
    if nid is null then insert into contatos(tipo,titulo,sub,valor,ordem) values (d->>'tipo',d->>'titulo',d->>'sub',d->>'valor',coalesce((d->>'ordem')::int,0)) returning id into nid;
    else update contatos set tipo=d->>'tipo',titulo=d->>'titulo',sub=d->>'sub',valor=d->>'valor',ordem=coalesce((d->>'ordem')::int,0) where id = nid; end if;
  else raise exception 'tabela invalida'; end if;
  return nid;
end $$;

select 'fotos ok' as resultado;
