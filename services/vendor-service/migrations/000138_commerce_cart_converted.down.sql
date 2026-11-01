DELETE FROM commerce_cart_history WHERE action = 'commerce.cart.converted';

ALTER TABLE commerce_cart_history
    DROP CONSTRAINT commerce_cart_history_action_chk;

ALTER TABLE commerce_cart_history
    ADD CONSTRAINT commerce_cart_history_action_chk
    CHECK (
        action IN (
            'commerce.cart.created',
            'commerce.cart.item_added',
            'commerce.cart.item_updated',
            'commerce.cart.item_removed',
            'commerce.cart.cleared',
            'commerce.cart.address_changed',
            'commerce.cart.address_removed',
            'commerce.cart.receiver_changed',
            'commerce.cart.receiver_removed',
            'commerce.cart.abandoned',
            'commerce.cart.expired',
            'commerce.cart.checkout_started',
            'commerce.cart.checkout_released'
        )
    );
