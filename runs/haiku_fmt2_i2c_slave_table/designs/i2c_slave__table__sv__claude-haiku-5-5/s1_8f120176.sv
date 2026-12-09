module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,
        S_AACK,
        S_WR,
        S_WACK,
        S_RD,
        S_RACK,
        S_IGN
    } state_t;

    state_t      state;
    logic [2:0]  cnt;
    logic [7:0]  sh;
    logic [7:0]  ptr;
    logic        first;
    logic [7:0]  rdata;

    // Synchronizers and glitch filters
    logic scl_s, scl_ss, scl_f;
    logic sda_s, sda_ss, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s   <= 1'b1;
            scl_ss  <= 1'b1;
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_s   <= 1'b1;
            sda_ss  <= 1'b1;
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_s  <= scl;
            scl_ss <= scl_s;
            sda_s  <= sda_i;
            sda_ss <= sda_s;

            if (scl_ss != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_ss;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_ss != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_ss;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end

            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    // Edge events on filtered lines
    logic scl_rise_ev, scl_fall_ev, start_ev, stop_ev;
    always_comb begin
        scl_rise_ev = scl_f & ~scl_p;
        scl_fall_ev = ~scl_f & scl_p;
        start_ev    = ~sda_f & sda_p & scl_f;
        stop_ev     = sda_f & ~sda_p & scl_f;
    end

    // Read data mux
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    // Main protocol state machine
    logic [7:0] nb;
    assign nb = {sh[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
            cnt   <= 3'd0;
            sh    <= 8'h00;
            ptr   <= 8'h00;
            first <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_ev) begin
            state <= S_ADDR;
            cnt   <= 3'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            cnt   <= 3'd0;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // waiting for START
                end

                S_ADDR: begin
                    if (scl_rise_ev) begin
                        sh <= nb;
                        if (cnt == 3'd7) begin
                            state <= S_AACK;
                            cnt   <= 3'd0;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end else if (scl_fall_ev) begin
                        sda_o <= 1'b1;
                    end
                end

                S_AACK: begin
                    if (scl_fall_ev) begin
                        sda_o <= (sh[7:1] == 7'h3C) ? 1'b0 : 1'b1;
                    end else if (scl_rise_ev) begin
                        if (sh[7:1] != 7'h3C) begin
                            state <= S_IGN;
                        end else if (sh[0]) begin
                            state <= S_RD;
                            sh    <= rdata;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                        end else begin
                            state <= S_WR;
                            cnt   <= 3'd0;
                            first <= 1'b1;
                        end
                    end
                end

                S_WR: begin
                    if (scl_rise_ev) begin
                        sh <= nb;
                        if (cnt == 3'd7) begin
                            state <= S_WACK;
                            cnt   <= 3'd0;
                            if (first) begin
                                ptr   <= nb;
                                first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= nb;
                                    8'd1: reg1_o <= nb;
                                    8'd2: reg2_o <= nb;
                                    8'd3: reg3_o <= nb;
                                    default: ;
                                endcase
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end else if (scl_fall_ev) begin
                        sda_o <= 1'b1;
                    end
                end

                S_WACK: begin
                    if (scl_fall_ev) begin
                        sda_o <= 1'b0;
                    end else if (scl_rise_ev) begin
                        state <= S_WR;
                    end
                end

                S_RD: begin
                    if (scl_fall_ev) begin
                        sda_o <= sh[7];
                        sh    <= {sh[6:0], 1'b0};
                    end else if (scl_rise_ev) begin
                        if (cnt == 3'd7) begin
                            state <= S_RACK;
                            cnt   <= 3'd0;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                S_RACK: begin
                    if (scl_fall_ev) begin
                        sda_o <= 1'b1;
                    end else if (scl_rise_ev) begin
                        if (sda_f) begin
                            state <= S_IGN;
                        end else begin
                            state <= S_RD;
                            sh    <= rdata;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd0;
                        end
                    end
                end

                S_IGN: begin
                    sda_o <= 1'b1;
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
