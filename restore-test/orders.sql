-- adds :n orders between :'t0' and :'t1', with two to four lines each
with o as (
  insert into orders(customer_id, created_at, status)
  select 1+floor(random()*20000)::int, ts, 'new' from (
    select :'t0'::timestamptz + random()*(:'t1'::timestamptz-:'t0'::timestamptz) ts from generate_series(1,:n) order by 1) x order by ts
  returning id)
insert into order_lines(order_id, product_id, quantity, unit_price)
select o.id, p.id, 1+floor(random()*5)::int, p.price
from o cross join lateral (select 1+floor(random()*500)::int pid from generate_series(1, 2+(o.id%3)::int)) k join products p on p.id=k.pid;
update orders set total=s.t from (select order_id, sum(quantity*unit_price) t from order_lines where order_id > (select coalesce(max(id),0) from orders where total>0) group by 1) s where s.order_id=orders.id;
