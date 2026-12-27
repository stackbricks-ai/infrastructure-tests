select 'customers', count(*) from customers;
select 'orders', count(*) from orders;
select 'order lines', count(*) from order_lines;
select 'documents', count(*) from documents;
select 'order value', sum(total) from orders;
select 'line value', sum(quantity*unit_price) from order_lines;
select 'paid orders', count(*) from orders where status='paid';
select 'latest order', to_char(max(created_at),'YYYY-MM-DD HH24:MI:SS') from orders;
