package com.newzkl.platform.app.scm;

import com.newzkl.platform.base.biz.goods.application.provider.GoodsTagProvider;
import com.newzkl.platform.base.biz.goods.domain.tag.DeliveryTimeTagDomain;
import com.newzkl.platform.base.biz.goods.domain.tag.FreeShippingTagDomain;
import com.newzkl.platform.base.biz.goods.domain.tag.ShortVideoTagDomain;
import com.newzkl.platform.base.biz.goods.domain.tag.SpuTagDomain;
import com.newzkl.platform.base.biz.goods.domain.tag.SpuTagPolicy;
import com.newzkl.platform.base.biz.goods.facade.GoodsTagFacade;
import com.newzkl.platform.base.biz.goods.model.tag.SpuTagDTO;
import com.newzkl.platform.base.biz.goods.model.tag.SpuTagDefinition;
import com.newzkl.platform.base.common.ddd.infrastructure.rpc.FacadeContractValidator;
import com.newzkl.platform.base.common.ddd.infrastructure.rpc.RpcReferenceBeanPostProcessor;
import com.newzkl.platform.base.common.ddd.model.enums.account.AccountEnum.Identity;
import com.newzkl.platform.base.common.ddd.model.vo.DisplayTagVO;
import org.junit.jupiter.api.Test;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.context.annotation.ClassPathBeanDefinitionScanner;
import org.springframework.core.type.filter.AssignableTypeFilter;
import java.util.List;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.Mockito.*;

class SpuTagAssemblyTest {
    @Test
    void isolatedTagComponentsScanAndRpcFiltersAcrossDomainsWithoutDatabase() {
        SpuTagDomain facts = mock(SpuTagDomain.class);
        SpuTagDTO margin = new SpuTagDTO();
        margin.setSpuId(8L);
        margin.setTagCode(SpuTagDefinition.HIGH_MARGIN);
        when(facts.list(List.of(8L))).thenReturn(List.of(margin));
        DeliveryTimeTagDomain delivery = mock(DeliveryTimeTagDomain.class);
        ShortVideoTagDomain shortVideo = mock(ShortVideoTagDomain.class);
        FreeShippingTagDomain freeShipping = mock(FreeShippingTagDomain.class);
        when(delivery.derive(anyList())).thenReturn(List.of());
        when(shortVideo.derive(anyList())).thenReturn(List.of());
        when(freeShipping.derive(anyList())).thenReturn(List.of());
        try (AnnotationConfigApplicationContext context = new AnnotationConfigApplicationContext()) {
            context.registerBean(SpuTagDomain.class, () -> facts);
            context.registerBean(DeliveryTimeTagDomain.class, () -> delivery);
            context.registerBean(ShortVideoTagDomain.class, () -> shortVideo);
            context.registerBean(FreeShippingTagDomain.class, () -> freeShipping);
            context.register(SpuTagPolicy.class, GoodsTagProvider.class, RpcReferenceBeanPostProcessor.class);
            List<Class<?>> adapters = List.of(
                    com.newzkl.platform.base.biz.market.infrastructure.adapt.api.GoodsTagApiImpl.class,
                    com.newzkl.platform.base.biz.store.infrastructure.adapt.api.GoodsTagApiImpl.class,
                    com.newzkl.platform.base.biz.order.infrastructure.adapt.api.GoodsTagApiImpl.class);
            ClassPathBeanDefinitionScanner scanner = new ClassPathBeanDefinitionScanner(context, false);
            adapters.forEach(adapter -> scanner.addIncludeFilter(new AssignableTypeFilter(adapter)));
            scanner.scan(adapters.stream().map(type -> type.getPackageName()).toArray(String[]::new));
            context.refresh();
            assertNull(FacadeContractValidator.signatureViolation(GoodsTagFacade.class));
            com.newzkl.platform.base.biz.market.domain.adapt.api.GoodsTagApi market = context.getBean(
                    com.newzkl.platform.base.biz.market.domain.adapt.api.GoodsTagApi.class);
            com.newzkl.platform.base.biz.store.domain.adapt.api.GoodsTagApi store = context.getBean(
                    com.newzkl.platform.base.biz.store.domain.adapt.api.GoodsTagApi.class);
            com.newzkl.platform.base.biz.order.domain.adapt.api.GoodsTagApi order = context.getBean(
                    com.newzkl.platform.base.biz.order.domain.adapt.api.GoodsTagApi.class);
            assertTrue(market.current(List.of(8L), Identity.MEMBER).getFirst().tags().isEmpty());
            assertEquals(List.of("HIGH_MARGIN"), store.current(List.of(8L), Identity.CHANNEL)
                    .getFirst().tags().stream().map(DisplayTagVO::code).toList());
            assertTrue(order.historical(order.capture(List.of(8L)), Identity.MEMBER).getFirst().tags().isEmpty());
            assertEquals("HIGH_MARGIN", order.historical(order.capture(List.of(8L)), Identity.CHANNEL)
                    .getFirst().tags().getFirst().code());
        }
    }
}
