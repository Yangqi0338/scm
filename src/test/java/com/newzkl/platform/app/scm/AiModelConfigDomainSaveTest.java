package com.newzkl.platform.app.scm;

import cn.hutool.json.JSONUtil;
import com.newzkl.platform.base.biz.ai.domain.adapt.repository.AiModelRepository;
import com.newzkl.platform.base.biz.ai.domain.model.AiModelConfigDomain;
import com.newzkl.platform.base.biz.ai.infrastructure.adapt.repository.AiModelRepositoryImpl;
import com.newzkl.platform.base.biz.ai.model.enums.AiEnum;
import com.newzkl.platform.base.biz.ai.model.model.AiModelDTO;
import com.newzkl.platform.base.biz.ai.model.model.AiModelSaveReq;
import com.newzkl.platform.base.biz.ai.model.model.AiModelSceneDTO;
import com.newzkl.platform.base.biz.ai.model.model.AiModelSceneSaveReq;
import com.newzkl.platform.base.common.core.mybatis.MybatisPlusConfig;
import com.newzkl.platform.base.common.ddd.utils.AutoFillFieldValueConfig;
import jakarta.annotation.Resource;
import org.junit.jupiter.api.Test;
import org.mybatis.spring.annotation.MapperScan;
import org.springframework.boot.SpringBootConfiguration;
import org.springframework.boot.autoconfigure.EnableAutoConfiguration;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.context.annotation.Import;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;
import java.util.concurrent.CountDownLatch;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * AI 模型配置保存落库集成测试
 *
 * <p>零 mock: 走真实配置源解析数据源, 复用生产同款领域服务与仓储链路直插真实库; 断言型用例带事务回滚,
 * 不留测试数据; 前置: 与本地启动 scm 相同的环境(配置中心与库可达, 模型相关表已建)</p>
 *
 * @author Reach
 */
@SpringBootTest(classes = AiModelConfigDomainSaveTest.TestApp.class,
        webEnvironment = SpringBootTest.WebEnvironment.NONE,
        properties = "spring.cloud.nacos.discovery.register-enabled=false")
class AiModelConfigDomainSaveTest {

    @Resource
    private AiModelConfigDomain aiModelConfigDomain;

    @Resource
    private AiModelRepository aiModelRepository;

    @Resource
    private JdbcTemplate jdbcTemplate;

    /**
     * 新增: 模型主数据与场景配置一并落库, 图标写库并可回读
     */
    @Test
    void saveShouldInsertModelWithIconAndScenes() throws InterruptedException {
        String modelCode = "HUI_WA_IMAGE";
        String icon = "https://zztp.zzxyg88.com/aiTaiwan/17906488730385jtsifmr.png";

        Long id = aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "通用生图模型", "HUIWA",
                AiEnum.ModelType.IMAGE, icon, List.of(newScene("场景图", 4, List.of("1:1", "16:9")))));

        assertThat(id).isNotNull();

//        Map<String, Object> row = jdbcTemplate.queryForMap(
//                "SELECT model_code, model_name, provider_code, model_type, status, icon FROM ai_model WHERE id = ?", id);
//        assertThat(row.get("model_code")).isEqualTo(modelCode);
//        assertThat(row.get("model_name")).isEqualTo("集成测试模型");
//        assertThat(row.get("provider_code")).isEqualTo("HUIWA");
//        assertThat(row.get("model_type")).isEqualTo("IMAGE");
//        assertThat(((Number) row.get("status")).intValue()).isEqualTo(1);
//        assertThat(row.get("icon")).isEqualTo(icon);

        AiModelDTO saved = aiModelRepository.findById(id).orElseThrow();
        System.out.println(JSONUtil.toJsonPrettyStr(saved));
        CountDownLatch countDownLatch = new CountDownLatch(1);
        countDownLatch.await();
//        assertThat(saved.getModelCode()).isEqualTo(modelCode);
//        assertThat(saved.getModelType()).isEqualTo(AiEnum.ModelType.IMAGE);
//        assertThat(saved.getIcon()).isEqualTo(icon);
//        assertThat(saved.getScenes()).hasSize(1);
//        AiModelSceneDTO scene = saved.getScenes().get(0);
//        assertThat(scene.getSceneCode()).isEqualTo("SCENE");
//        assertThat(scene.getEnabled()).isEqualTo(1);
//        assertThat(scene.getSupportedFormats()).containsExactly("jpg", "png");
//        assertThat(scene.getRatios()).containsExactly("1:1", "16:9");
//        assertThat(scene.getResolutions()).containsExactly("2K");
//        assertThat(scene.getOutputCountLimit()).isEqualTo(4);
    }

    /**
     * 更新: 字段与场景刷新; 不传图标保留原值, 传值则替换
     */
    @Transactional
    @Test
    void updateShouldRefreshFieldsAndKeepIconWhenRequestOmitsIcon() {
        String modelCode = "IT_UPDATE_" + System.currentTimeMillis();
        String firstIcon = "https://cdn.test/icon-a.png";

        Long id = aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "初始名称", "HUIWA",
                AiEnum.ModelType.IMAGE, firstIcon, List.of(newScene("场景图", 4, List.of("1:1")))));

        aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "更新后名称", "HUIWA",
                AiEnum.ModelType.IMAGE, null, List.of(newScene("场景图·改", 3, List.of("1:1", "4:3")))));

        AiModelDTO updated = aiModelRepository.findById(id).orElseThrow();
        assertThat(updated.getModelName()).isEqualTo("更新后名称");
        assertThat(updated.getIcon()).isEqualTo(firstIcon);
        assertThat(updated.getScenes().get(0).getSceneName()).isEqualTo("场景图·改");
        assertThat(updated.getScenes().get(0).getInputImageCount()).isEqualTo(3);
        assertThat(updated.getScenes().get(0).getRatios()).containsExactly("1:1", "4:3");

        aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "更新后名称", "HUIWA",
                AiEnum.ModelType.IMAGE, "https://cdn.test/icon-b.png",
                List.of(newScene("场景图·改", 3, List.of("1:1", "4:3")))));

        assertThat(aiModelRepository.findById(id).orElseThrow().getIcon())
                .isEqualTo("https://cdn.test/icon-b.png");
    }

    /**
     * 幂等 upsert: 同一编码重复保存, 命中已有记录转更新, 不新增行
     */
    @Transactional
    @Test
    void saveShouldUpsertByIdempotentModelCode() {
        String modelCode = "IT_UPSERT_" + System.currentTimeMillis();
        String icon = "https://cdn.test/icon-a.png";

        Long first = aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "初始名称", "HUIWA",
                AiEnum.ModelType.IMAGE, icon, List.of(newScene("场景图", 4, List.of("1:1")))));
        Long second = aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "改名后名称", "HUIWA",
                AiEnum.ModelType.IMAGE, null, List.of(newScene("场景图", 2, List.of("1:1")))));

        assertThat(second).isEqualTo(first);

        AiModelDTO saved = aiModelRepository.findById(first).orElseThrow();
        assertThat(saved.getModelName()).isEqualTo("改名后名称");
        assertThat(saved.getIcon()).isEqualTo(icon);
        assertThat(saved.getScenes()).hasSize(1);
        assertThat(saved.getScenes().get(0).getInputImageCount()).isEqualTo(2);

        Integer rows = jdbcTemplate.queryForObject(
                "SELECT COUNT(*) FROM ai_model WHERE model_code = ?", Integer.class, modelCode);
        assertThat(rows).isEqualTo(1);
    }

    /**
     * 场景合并: 只提交新增场景, 既有场景保持不变; 停用场景传 enabled=false
     */
    @Transactional
    @Test
    void saveShouldMergeScenesAndKeepAbsentOnes() {
        String modelCode = "IT_MERGE_" + System.currentTimeMillis();

        Long id = aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "合并测试模型", "HUIWA",
                AiEnum.ModelType.IMAGE, null, List.of(
                        newScene("WHITE_BG", "白底图", true, 1, List.of()),
                        newScene("SCENE", "场景图", true, 4, List.of("1:1")))));

        aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "合并测试模型", "HUIWA",
                AiEnum.ModelType.IMAGE, null, List.of(newScene("SUIT", "商品套图", true, 4, List.of("1:1")))));

        AiModelDTO merged = aiModelRepository.findById(id).orElseThrow();
        assertThat(merged.getScenes()).extracting(AiModelSceneDTO::getSceneCode)
                .containsExactlyInAnyOrder("WHITE_BG", "SCENE", "SUIT");

        aiModelConfigDomain.save(new AiModelSaveReq(modelCode, "合并测试模型", "HUIWA",
                AiEnum.ModelType.IMAGE, null, List.of(newScene("WHITE_BG", "白底图", false, 1, List.of()))));

        AiModelSceneDTO whiteBg = aiModelRepository.findById(id).orElseThrow().getScenes().stream()
                .filter(scene -> "WHITE_BG".equals(scene.getSceneCode())).findFirst().orElseThrow();
        assertThat(whiteBg.getEnabled()).isEqualTo(0);
        assertThat(aiModelRepository.findEnabledScene(id, AiEnum.ModelSceneCode.WHITE_BG)).isEmpty();
        assertThat(aiModelRepository.findEnabledScene(id, AiEnum.ModelSceneCode.SUIT)).isPresent();
    }

    private static AiModelSceneSaveReq newScene(String sceneName, int inputImageCount, List<String> ratios) {
//        return new AiModelSceneSaveReq("SCENE", sceneName, true, inputImageCount, 15,
//                List.of("jpg", "png"), 1000, ratios, List.of("2K", "4K"), 4, null, null, null);
        return null;
    }

    private static AiModelSceneSaveReq newScene(String sceneCode, String sceneName, boolean enabled,
                                                int inputImageCount, List<String> ratios) {
        // 分辨率仅场景图支持, 背景提示词上限仅白底图为 500
        List<String> resolutions = "SCENE".equals(sceneCode) ? List.of("2K", "4K") : List.of();
        int descriptionLimit = "WHITE_BG".equals(sceneCode) ? 500 : 1000;
//        return new AiModelSceneSaveReq(sceneCode, sceneName, enabled, inputImageCount, 15,
//                List.of("jpg", "png"), descriptionLimit, ratios, resolutions, 4, null, null, null);
        return null;
    }

    /**
     * 测试专用最小启动配置
     *
     * <p>只装配数据源自动配置与模型领域所需 bean, 不加载后台任务、消息消费与插件装配,
     * 避免测试受本地端口占用与服务注册影响</p>
     */
    @SpringBootConfiguration
    @EnableAutoConfiguration
    @MapperScan("com.newzkl.platform.base.biz.ai.infrastructure.dao")
    @Import({MybatisPlusConfig.class, AutoFillFieldValueConfig.class,
            AiModelConfigDomain.class, AiModelRepositoryImpl.class})
    static class TestApp {
    }
}