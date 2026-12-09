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
        S_IDLE, S_RX, S_ACK_TX, S_TX, S_MACK, S_MACK_OK
    } state_t;

    typedef enum logic [1:0] {
        K_ADDR, K_PTR, K_DATA
    } kind_t;

    state_t state;
    kind_t  kind;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & ~sda_f & sda_p;
    assign stop_c   = scl_f & scl_p & sda_f & ~sda_p;

    logic [7:0] regs [0:3];
    logic [7:0] ptr;
    logic [7:0] shift;
    logic [3:0] cnt;
    logic       rw;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = regs[0];
            8'd1:    rdata = regs[1];
            8'd2:    rdata = regs[2];
            8'd3:    rdata = regs[3];
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            kind  <= K_ADDR;
            sda_o <= 1'b1;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
            cnt   <= 4'd0;
            rw    <= 1'b0;
            shift <= 8'h00;
            ptr   <= 8'h00;
            regs[0] <= 8'h00;
            regs[1] <= 8'h00;
            regs[2] <= 8'h00;
            regs[3] <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= S_RX;
                kind  <= K_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_RX: begin
                        if (cnt != 4'd8) begin
                            shift <= {shift[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                    S_ACK_TX: begin
                        if (kind == K_PTR) begin
                            ptr <= shift;
                        end else if (kind == K_DATA) begin
                            if (ptr[7:2] == 6'd0)
                                regs[ptr[1:0]] <= shift;
                            ptr <= ptr + 8'd1;
                        end
                    end
                    S_MACK: begin
                        if (sda_f == 1'b0) state <= S_MACK_OK;
                        else               state <= S_IDLE;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_RX: begin
                        if (cnt == 4'd8) begin
                            if (kind == K_ADDR) begin
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= shift[0];
                                    state <= S_ACK_TX;
                                end else begin
                                    state <= S_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACK_TX;
                            end
                        end
                    end
                    S_ACK_TX: begin
                        if (kind == K_ADDR && rw) begin
                            state <= S_TX;
                            shift <= rdata;
                            sda_o <= rdata[7];
                            cnt   <= 4'd1;
                            ptr   <= ptr + 8'd1;
                        end else begin
                            state <= S_RX;
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            if (kind == K_ADDR)      kind <= K_PTR;
                            else                     kind <= K_DATA;
                        end
                    end
                    S_TX: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_MACK;
                        end else begin
                            sda_o <= shift[6];
                            shift <= {shift[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                    S_MACK_OK: begin
                        state <= S_TX;
                        shift <= rdata;
                        sda_o <= rdata[7];
                        cnt   <= 4'd1;
                        ptr   <= ptr + 8'd1;
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
